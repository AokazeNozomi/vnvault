#pragma once
#include "packet.h"
#include <gst/gst.h>
#include <gst/app/gstappsink.h>
#include <gst/app/gstappsrc.h>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

namespace streaming {
struct Frame {
  int width;
  int height;
  std::vector<uint8_t> pixels;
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
  std::function<void()> notify_;
  mutable std::mutex frame_lock_;
  int64_t count_ = 0;
  std::shared_ptr<Frame> frame_;
  std::string failure_;
};
}  // namespace streaming
