#include "include/gstreamer_flutter/gstreamer_flutter_plugin.h"
#include "player.h"

namespace {
using Snapshot = std::shared_ptr<const streaming::Frame>;
struct StreamTexture {
  FlPixelBufferTexture parent;
  streaming::Player* player;
  Snapshot* displayed;
};
struct StreamTextureClass { FlPixelBufferTextureClass parent; };
G_DEFINE_TYPE(StreamTexture, stream_texture, fl_pixel_buffer_texture_get_type())

gboolean CopyPixels(FlPixelBufferTexture* texture, const uint8_t** pixels,
                    uint32_t* width, uint32_t* height, GError**) {
  auto* self = reinterpret_cast<StreamTexture*>(texture);
  // The renderer may use these bytes until its next copy_pixels call.
  *self->displayed = self->player->Latest();
  if (!*self->displayed) {
    // A texture may be painted before the first packet or while closing.
    // Flutter reads GError on FALSE. Waiting for pixels is a normal state.
    static constexpr uint8_t black[] = {0, 0, 0, 255};
    *width = *height = 1;
    *pixels = black;
    return TRUE;
  }
  const auto& frame = **self->displayed;
  *width = frame.width;
  *height = frame.height;
  *pixels = frame.pixels;
  return TRUE;
}

void stream_texture_class_init(StreamTextureClass* klass) {
  FL_PIXEL_BUFFER_TEXTURE_CLASS(klass)->copy_pixels = CopyPixels;
  G_OBJECT_CLASS(klass)->finalize = [](GObject* obj) {
    auto* texture = reinterpret_cast<StreamTexture*>(obj);
    delete texture->displayed;
    delete texture->player;
    G_OBJECT_CLASS(stream_texture_parent_class)->finalize(obj);
  };
}

void stream_texture_init(StreamTexture* texture) {
  texture->displayed = new Snapshot();
  texture->player = new streaming::Player();
}

struct Plugin {
  FlTextureRegistrar* registrar;
  StreamTexture* texture = nullptr;

  ~Plugin() {
    Close();
    g_object_unref(registrar);
  }

  void Close() {
    if (!texture) return;
    texture->player->Stop();
    fl_texture_registrar_unregister_texture(registrar, FL_TEXTURE(texture));
    g_clear_object(&texture);
  }

  FlMethodResponse* Handle(FlMethodCall* call) {
    const std::string method(fl_method_call_get_name(call));
    FlValue* args = fl_method_call_get_args(call);
    if (method == "open") {
      if (texture) return Failure("Close the existing player");
      texture = static_cast<StreamTexture*>(g_object_new(stream_texture_get_type(), nullptr));
      if (!fl_texture_registrar_register_texture(registrar, FL_TEXTURE(texture))) {
        g_clear_object(&texture);
        return Failure("Texture registration failed");
      }
      const auto err = texture->player->Start(
          fl_value_get_bool(fl_value_lookup_string(args, "audio")),
          fl_value_get_bool(fl_value_lookup_string(args, "software")),
          [this]() { fl_texture_registrar_mark_texture_frame_available(registrar, FL_TEXTURE(texture)); });
      if (!err.empty()) {
        Close();
        return Failure(err.c_str());
      }
      g_autoptr(FlValue) result = fl_value_new_map();
      fl_value_set_string_take(result, "id", fl_value_new_int(texture->player->id()));
      fl_value_set_string_take(result, "texture", fl_value_new_int(fl_texture_get_id(FL_TEXTURE(texture))));
      fl_value_set_string_take(result, "decoder", fl_value_new_string(texture->player->decoder()));
      return FL_METHOD_RESPONSE(fl_method_success_response_new(result));
    }
    if (!texture || fl_value_get_int(args) != texture->player->id()) return Failure("No matching player");
    if (method == "close") {
      Close();
      return FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
    }
    if (method == "queued") {
      g_autoptr(FlValue) result = fl_value_new_map();
      fl_value_set_string_take(result, "video", fl_value_new_int(texture->player->queued(false)));
      fl_value_set_string_take(result, "audio", fl_value_new_int(texture->player->queued(true)));
      return FL_METHOD_RESPONSE(fl_method_success_response_new(result));
    }
    if (method == "frames") {
      const auto error = texture->player->Error();
      if (!error.empty()) return Failure(error.c_str());
      g_autoptr(FlValue) count = fl_value_new_int(texture->player->frame_count());
      return FL_METHOD_RESPONSE(fl_method_success_response_new(count));
    }
    return FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  static FlMethodResponse* Failure(const char* reason) {
    return FL_METHOD_RESPONSE(fl_method_error_response_new("gstreamer", reason, nullptr));
  }
};
}  // namespace

void gstreamer_flutter_plugin_register_with_registrar(FlPluginRegistrar* registrar) {
  auto* plugin = new Plugin{FL_TEXTURE_REGISTRAR(g_object_ref(fl_plugin_registrar_get_texture_registrar(registrar)))};
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_autoptr(FlMethodChannel) channel = fl_method_channel_new(
      fl_plugin_registrar_get_messenger(registrar), "gstreamer_flutter/player", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, [](FlMethodChannel*, FlMethodCall* call, gpointer data) {
    g_autoptr(FlMethodResponse) response = static_cast<Plugin*>(data)->Handle(call);
    fl_method_call_respond(call, response, nullptr);
  }, plugin, [](gpointer data) { delete static_cast<Plugin*>(data); });
}
