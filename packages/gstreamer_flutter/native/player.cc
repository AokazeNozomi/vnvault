#include "player.h"
#include <gst/video/video.h>
#include <atomic>
#include <cstring>
#include <unordered_map>

namespace {
// IDs instead of pointers keep stale Dart handles invalid after engine teardown.
std::mutex players_lock;
std::unordered_map<int64_t, streaming::Player*> players;
std::atomic<int64_t> next_id{1};

std::string TakeError(GError* error) {
  if (!error) return "Could not create GStreamer pipeline";
  std::string message(error->message);
  g_error_free(error);
  return message;
}
}  // namespace

namespace streaming {
Player::Player() : id_(next_id++) {}
Player::~Player() { Stop(); }

std::string Player::Start(bool audio, bool software, std::function<void()> notify) {
  if (pipeline_) return "Player already started";
  GError* error = nullptr;
  if (!gst_init_check(nullptr, nullptr, &error)) return TakeError(error);
#if defined(_WIN32)
  decoder_ = "d3d11h264dec";
#elif defined(__APPLE__)
  decoder_ = "vtdec_hw";
#else
  decoder_ = "vah264dec";
#endif
  if (software) decoder_ = "avdec_h264";
  // No URI or user-provided launch string passes into the pipeline.
  std::string launch =
      "appsrc name=video is-live=true format=time do-timestamp=true "
      "caps=video/x-h264,stream-format=byte-stream,alignment=au "
      "! h264parse ! ";
  launch += decoder_;
  launch += " ! videoconvert ! video/x-raw,format="
#ifdef __APPLE__
      "BGRA"
#else
      "RGBA"
#endif
      " ! appsink name=frames max-buffers=1 drop=true async=false sync=false";
  if (audio) {
    launch += " appsrc name=audio is-live=true format=time do-timestamp=true "
              "caps=audio/x-opus,rate=48000,channels=2,channel-mapping-family=0 "
              "! opusdec ! audioconvert ! audioresample ! autoaudiosink";
  }
  pipeline_ = gst_parse_launch_full(launch.c_str(), nullptr,
                                    GST_PARSE_FLAG_FATAL_ERRORS, &error);
  if (error || !pipeline_) {
    Stop();
    return TakeError(error);
  }
  video_ = GST_APP_SRC(gst_bin_get_by_name(GST_BIN(pipeline_), "video"));
  if (audio) audio_ = GST_APP_SRC(gst_bin_get_by_name(GST_BIN(pipeline_), "audio"));
  sink_ = GST_APP_SINK(gst_bin_get_by_name(GST_BIN(pipeline_), "frames"));
  notify_ = std::move(notify);
  GstAppSinkCallbacks callbacks{};
  callbacks.new_sample = OnSample;
  gst_app_sink_set_callbacks(sink_, &callbacks, this, nullptr);
  if (gst_element_set_state(pipeline_, GST_STATE_PLAYING) == GST_STATE_CHANGE_FAILURE) {
    const auto reason = Error();
    Stop();
    return reason.empty() ? "Could not start GStreamer" : reason;
  }
  std::lock_guard<std::mutex> lock(players_lock);
  players.emplace(id_, this);
  return {};
}

void Player::Stop() {
  {
    std::lock_guard<std::mutex> lock(players_lock);
    players.erase(id_);
  }
  // Wait for streaming threads before releasing the Flutter notification target.
  if (pipeline_) gst_element_set_state(pipeline_, GST_STATE_NULL);
  gst_clear_object(&sink_);
  gst_clear_object(&audio_);
  gst_clear_object(&video_);
  gst_clear_object(&pipeline_);
  notify_ = nullptr;
  std::lock_guard<std::mutex> lock(frame_lock_);
  frame_.reset();
}

std::string Player::Error() {
  if (!pipeline_ || !failure_.empty()) return failure_;
  GstBus* bus = gst_element_get_bus(pipeline_);
  GstMessage* msg = gst_bus_pop_filtered(bus, GST_MESSAGE_ERROR);
  if (msg) {
    GError* error = nullptr;
    gst_message_parse_error(msg, &error, nullptr);
    failure_ = TakeError(error);
    gst_message_unref(msg);
  }
  gst_object_unref(bus);
  return failure_;
}

int Player::Push(bool audio, const uint8_t* bytes, int length, int64_t timestamp_us) {
  auto* src = audio ? audio_ : video_;
  if (!src || !bytes || length <= 0 || length > (audio ? 65536 : 8 * 1024 * 1024) ||
      timestamp_us < -1 || timestamp_us > INT64_MAX / 1000) return -2;
  // Refuse overload. Dropping an arbitrary compressed delta breaks its successors.
  if (gst_app_src_get_current_level_buffers(src) >= (audio ? 12u : 4u)) return 1;
  GstBuffer* buffer = gst_buffer_new_allocate(nullptr, static_cast<gsize>(length), nullptr);
  if (!buffer) return -3;
  gst_buffer_fill(buffer, 0, bytes, static_cast<gsize>(length));
  if (timestamp_us >= 0) GST_BUFFER_PTS(buffer) = static_cast<GstClockTime>(timestamp_us) * GST_USECOND;
  return gst_app_src_push_buffer(src, buffer) == GST_FLOW_OK ? 0 : -3;
}

GstFlowReturn Player::OnSample(GstAppSink* sink, gpointer context) {
  auto* player = static_cast<Player*>(context);
  GstSample* sample = gst_app_sink_pull_sample(sink);
  if (!sample) return GST_FLOW_EOS;
  GstVideoInfo info{};
  GstVideoFrame mapped{};
  if (!gst_video_info_from_caps(&info, gst_sample_get_caps(sample)) ||
      info.width <= 0 || info.height <= 0 || info.width > 4096 || info.height > 4096 ||
      !gst_video_frame_map(&mapped, &info, gst_sample_get_buffer(sample), GST_MAP_READ)) {
    gst_sample_unref(sample);
    return GST_FLOW_ERROR;
  }
  auto frame = std::make_shared<Frame>();
  frame->width = info.width;
  frame->height = info.height;
  const auto row = static_cast<size_t>(info.width) * 4;
  frame->pixels.resize(row * info.height);
  const auto* source = static_cast<const uint8_t*>(GST_VIDEO_FRAME_PLANE_DATA(&mapped, 0));
  for (int y = 0; y < info.height; ++y) {
    std::memcpy(frame->pixels.data() + y * row, source + y * GST_VIDEO_FRAME_PLANE_STRIDE(&mapped, 0), row);
  }
  gst_video_frame_unmap(&mapped);
  gst_sample_unref(sample);
  {
    std::lock_guard<std::mutex> lock(player->frame_lock_);
    player->frame_ = std::move(frame);
    ++player->count_;
  }
  player->notify_();
  return GST_FLOW_OK;
}

int64_t Player::frame_count() const {
  std::lock_guard<std::mutex> lock(frame_lock_);
  return count_;
}

std::shared_ptr<const Frame> Player::Latest() {
  std::lock_guard<std::mutex> lock(frame_lock_);
  return frame_;
}
}  // namespace streaming

int32_t stream_push_packet(int64_t id, int32_t audio, const uint8_t* bytes,
                           int32_t length, int64_t timestamp_us) {
  std::lock_guard<std::mutex> lock(players_lock);
  const auto it = players.find(id);
  if (it == players.end()) return -1;
  return it->second->Push(audio != 0, bytes, length, timestamp_us);
}
