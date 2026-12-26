#import "GstreamerFlutterPlugin.h"
#import <CoreVideo/CoreVideo.h>
#include "../../native/player.cc"

// iOS ships static plugins. Referencing their registration symbols also
// ensures the linker keeps exactly the modules used by the packet pipeline.
extern "C" {
GST_PLUGIN_STATIC_DECLARE(coreelements);
GST_PLUGIN_STATIC_DECLARE(app);
GST_PLUGIN_STATIC_DECLARE(applemedia);
GST_PLUGIN_STATIC_DECLARE(videoparsersbad);
GST_PLUGIN_STATIC_DECLARE(videoconvertscale);
GST_PLUGIN_STATIC_DECLARE(opus);
GST_PLUGIN_STATIC_DECLARE(audioconvert);
GST_PLUGIN_STATIC_DECLARE(audioresample);
GST_PLUGIN_STATIC_DECLARE(autodetect);
GST_PLUGIN_STATIC_DECLARE(osxaudio);
#if defined(VNVAULT_GST_LIBAV)
GST_PLUGIN_STATIC_DECLARE(libav);
#endif
}

static bool InitializeGStreamer() {
  static dispatch_once_t once;
  static bool initialized = false;
  dispatch_once(&once, ^{
    if (!gst_init_check(nullptr, nullptr, nullptr)) return;
    GST_PLUGIN_STATIC_REGISTER(coreelements);
    GST_PLUGIN_STATIC_REGISTER(app);
    GST_PLUGIN_STATIC_REGISTER(applemedia);
    GST_PLUGIN_STATIC_REGISTER(videoparsersbad);
    GST_PLUGIN_STATIC_REGISTER(videoconvertscale);
    GST_PLUGIN_STATIC_REGISTER(opus);
    GST_PLUGIN_STATIC_REGISTER(audioconvert);
    GST_PLUGIN_STATIC_REGISTER(audioresample);
    GST_PLUGIN_STATIC_REGISTER(autodetect);
    GST_PLUGIN_STATIC_REGISTER(osxaudio);
#if defined(VNVAULT_GST_LIBAV)
    GST_PLUGIN_STATIC_REGISTER(libav);
#endif
    initialized = true;
  });
  return initialized;
}

@interface StreamTexture : NSObject<FlutterTexture> {
 @public
  streaming::Player player;
}
@end

@implementation StreamTexture
- (CVPixelBufferRef)copyPixelBuffer {
  const auto frame = player.Latest();
  if (!frame) return nullptr;
  CVPixelBufferRef pixelBuffer = nullptr;
  NSDictionary* attrs = @{ (id)kCVPixelBufferIOSurfacePropertiesKey : @{} };
  if (CVPixelBufferCreate(nullptr, frame->width, frame->height,
      kCVPixelFormatType_32BGRA, (__bridge CFDictionaryRef)attrs,
      &pixelBuffer) != kCVReturnSuccess) return nullptr;
  if (CVPixelBufferLockBaseAddress(pixelBuffer, 0) != kCVReturnSuccess) {
    CVPixelBufferRelease(pixelBuffer);
    return nullptr;
  }
  auto* dest = static_cast<uint8_t*>(CVPixelBufferGetBaseAddress(pixelBuffer));
  const auto stride = CVPixelBufferGetBytesPerRow(pixelBuffer);
  const size_t row = frame->width * 4;
  for (int y = 0; y < frame->height; ++y) {
    std::memcpy(dest + stride * y, frame->pixels + row * y, row);
  }
  CVPixelBufferUnlockBaseAddress(pixelBuffer, 0);
  return pixelBuffer;
}
@end

@implementation GstreamerFlutterPlugin {
  id<FlutterTextureRegistry> _textures;
  StreamTexture* _texture;
  int64_t _textureId;
}

+ (void)registerWithRegistrar:(NSObject<FlutterPluginRegistrar>*)registrar {
  auto* channel = [FlutterMethodChannel methodChannelWithName:@"gstreamer_flutter/player"
                                             binaryMessenger:registrar.messenger];
  auto* plugin = [[GstreamerFlutterPlugin alloc] init];
  plugin->_textures = registrar.textures;
  [registrar addMethodCallDelegate:plugin channel:channel];
  [registrar publish:plugin];
}

- (void)close {
  if (!_texture) return;
  _texture->player.Stop();
  if (_textureId >= 0) {
    [_textures unregisterTexture:_textureId];
  }
  _textureId = -1;
  _texture = nil;
}

- (void)dealloc {
  [self close];
}

- (void)detachFromEngineForRegistrar:(NSObject<FlutterPluginRegistrar>*)registrar {
  [self close];
}

- (void)handleMethodCall:(FlutterMethodCall*)call result:(FlutterResult)result {
  if ([call.method isEqualToString:@"open"]) {
    if (!InitializeGStreamer()) {
      result([FlutterError errorWithCode:@"gstreamer" message:@"Could not initialize GStreamer" details:nil]);
      return;
    }
    if (_texture) {
      result([FlutterError errorWithCode:@"busy" message:@"Close the existing player" details:nil]);
      return;
    }
    StreamTexture* texture = [[StreamTexture alloc] init];
    const int64_t textureId = [_textures registerTexture:texture];
    if (textureId < 0) {
      result([FlutterError errorWithCode:@"gstreamer" message:@"Could not register texture" details:nil]);
      return;
    }
    _texture = texture;
    _textureId = textureId;
    __weak id<FlutterTextureRegistry> weakRegistry = _textures;
    const auto error = _texture->player.Start(
        [call.arguments[@"audio"] boolValue], [call.arguments[@"software"] boolValue],
        [weakRegistry, textureId]() {
          id<FlutterTextureRegistry> registry = weakRegistry;
          [registry textureFrameAvailable:textureId];
        });
    if (!error.empty()) {
      [self close];
      result([FlutterError errorWithCode:@"gstreamer" message:@(error.c_str()) details:nil]);
      return;
    }
    result(@{@"id": @(_texture->player.id()), @"texture": @(textureId),
             @"decoder": @(_texture->player.decoder())});
  } else if (!_texture || [call.arguments longLongValue] != _texture->player.id()) {
    result([FlutterError errorWithCode:@"closed" message:@"No matching player" details:nil]);
  } else if ([call.method isEqualToString:@"close"]) {
    [self close];
    result(nil);
  } else if ([call.method isEqualToString:@"queued"]) {
    result(@{@"video": @(_texture->player.queued(false)), @"audio": @(_texture->player.queued(true))});
  } else if ([call.method isEqualToString:@"frames"]) {
    const auto error = _texture->player.Error();
    if (!error.empty()) {
      result([FlutterError errorWithCode:@"gstreamer" message:@(error.c_str()) details:nil]);
      return;
    }
    result(@(_texture->player.frame_count()));
  } else {
    result(FlutterMethodNotImplemented);
  }
}
@end
