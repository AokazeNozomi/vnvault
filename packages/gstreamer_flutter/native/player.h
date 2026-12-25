#pragma once
#include "packet.h"
#include <gst/gst.h>
#include <gst/app/gstappsink.h>
#include <gst/app/gstappsrc.h>
#include <gst/video/video.h>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

#if defined(_WIN32) || defined(__linux__)
struct _GstH264NalParser;
#endif

namespace streaming {
struct Frame {
  Frame() = default;
  Frame(const Frame&) = delete;
  Frame& operator=(const Frame&) = delete;
  ~Frame() {
    if (mapped) gst_video_frame_unmap(&video);
  }
  int width;
  int height;
  const uint8_t* pixels = nullptr;
  GstVideoFrame video{};
  bool mapped = false;
  std::vector<uint8_t> packed;
};

class Player {
 public:
  Player();
  ~Player();
  Player(const Player&) = delete;
  Player& operator=(const Player&) = delete;
  std::string Start(bool audio, bool software, std::function<void()> notify);
  void Stop();
  std::shared_ptr<const Frame> Latest();
  int64_t id() const { return id_; }
  const char* decoder() const { return decoder_; }
  int64_t frame_count() const;
  int64_t queued(bool audio) const {
    auto* source = audio ? audio_ : video_;
    return source ? static_cast<int64_t>(gst_app_src_get_current_level_buffers(source)) : 0;
  }
  std::string Error();
  int Push(bool audio, const uint8_t* bytes, int length, int64_t timestamp_us);

 private:
  static GstFlowReturn OnSample(GstAppSink* sink, gpointer context);
  int64_t id_;
  const char* decoder_ = nullptr;
  GstElement* pipeline_ = nullptr;
  GstAppSrc* video_ = nullptr;
  GstAppSrc* audio_ = nullptr;
  GstAppSink* sink_ = nullptr;
#if defined(_WIN32) || defined(__linux__)
  _GstH264NalParser* headers_ = nullptr;
#endif
  std::function<void()> notify_;
  mutable std::mutex frame_lock_;
  int64_t count_ = 0;
  std::shared_ptr<Frame> frame_;
  std::string failure_;
};
}  // namespace streaming
