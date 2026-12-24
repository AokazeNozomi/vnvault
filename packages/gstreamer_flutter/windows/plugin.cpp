#include "include/gstreamer_flutter/gstreamer_flutter_plugin.h"
#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>
#include <flutter_messenger.h>
#include "player.h"

namespace {
using Value = flutter::EncodableValue;
using Map = flutter::EncodableMap;

struct Pixels {
  FlutterDesktopPixelBuffer buffer{};
  std::shared_ptr<const streaming::Frame> frame;
};

class Plugin final : public flutter::Plugin {
 public:
  Plugin(flutter::PluginRegistrarWindows* registrar,
         FlutterDesktopMessengerRef messenger)
      : messenger_(FlutterDesktopMessengerAddRef(messenger)),
        textures_(registrar->texture_registrar()),
        channel_(registrar->messenger(), "gstreamer_flutter/player",
                 &flutter::StandardMethodCodec::GetInstance()) {
    channel_.SetMethodCallHandler([this](const auto& call, auto result) {
      if (call.method_name() == "open") {
        if (player_) return result->Error("busy", "Close the existing player");
        const auto& args = std::get<Map>(*call.arguments());
        player_ = std::make_shared<streaming::Player>();
        texture_ = std::make_shared<flutter::TextureVariant>(
            flutter::PixelBufferTexture([player = player_](size_t, size_t)
                -> const FlutterDesktopPixelBuffer* {
              auto frame = player->Latest();
              if (!frame) return nullptr;
              auto* pixels = new Pixels;
              pixels->frame = std::move(frame);
              pixels->buffer.buffer = pixels->frame->pixels;
              pixels->buffer.width = pixels->frame->width;
              pixels->buffer.height = pixels->frame->height;
              pixels->buffer.release_context = pixels;
              pixels->buffer.release_callback = [](void* p) { delete static_cast<Pixels*>(p); };
              return &pixels->buffer;
            }));
        texture_id_ = textures_->RegisterTexture(texture_.get());
        if (texture_id_ < 0) {
          Close();
          return result->Error("texture", "Texture registration failed");
        }
        auto error = player_->Start(std::get<bool>(args.at(Value("audio"))),
                                    std::get<bool>(args.at(Value("software"))),
            [this]() {
              FlutterDesktopMessengerLock(messenger_);
              if (FlutterDesktopMessengerIsAvailable(messenger_)) {
                textures_->MarkTextureFrameAvailable(texture_id_);
              }
              FlutterDesktopMessengerUnlock(messenger_);
            });
        if (!error.empty()) {
          Close();
          return result->Error("gstreamer", error);
        }
        return result->Success(Value(Map{
            {Value("id"), Value(player_->id())},
            {Value("texture"), Value(texture_id_)},
            {Value("decoder"), Value(player_->decoder())}}));
      }
      if (!player_ || call.arguments()->LongValue() != player_->id()) {
        return result->Error("closed", "No matching player");
      }
      if (call.method_name() == "close") {
        Close();
        return result->Success();
      }
      if (call.method_name() == "queued") {
        return result->Success(Value(Map{
            {Value("video"), Value(player_->queued(false))},
            {Value("audio"), Value(player_->queued(true))}}));
      }
      if (call.method_name() == "frames") {
        const auto error = player_->Error();
        if (!error.empty()) return result->Error("gstreamer", error);
        return result->Success(Value(player_->frame_count()));
      }
      result->NotImplemented();
    });
  }

  ~Plugin() override {
    // Registrar teardown may happen after the engine has disconnected its
    // messenger. Stop the worker before attempting any engine callbacks.
    if (player_) player_->Stop();
    if (FlutterDesktopMessengerIsAvailable(messenger_)) {
      channel_.SetMethodCallHandler(nullptr);
      UnregisterTexture();
    }
    FlutterDesktopMessengerRelease(messenger_);
  }

 private:
  void Close() {
    if (!player_) return;
    player_->Stop();
    UnregisterTexture();
    player_.reset();
  }

  void UnregisterTexture() {
    if (texture_id_ >= 0) {
      textures_->UnregisterTexture(texture_id_, [keep = texture_]() {});
    }
    texture_.reset();
    texture_id_ = -1;
  }

  FlutterDesktopMessengerRef messenger_;
  flutter::TextureRegistrar* textures_;
  flutter::MethodChannel<Value> channel_;
  std::shared_ptr<streaming::Player> player_;
  std::shared_ptr<flutter::TextureVariant> texture_;
  int64_t texture_id_ = -1;
};
}  // namespace

void GstreamerFlutterPluginRegisterWithRegistrar(FlutterDesktopPluginRegistrarRef registrar) {
  auto* windows = flutter::PluginRegistrarManager::GetInstance()
      ->GetRegistrar<flutter::PluginRegistrarWindows>(registrar);
  windows->AddPlugin(std::make_unique<Plugin>(
      windows, FlutterDesktopPluginRegistrarGetMessenger(registrar)));
}
