#import "GstreamerFlutterPlugin.h"
#import <CoreVideo/CoreVideo.h>
#include "../../native/player.cc"

// The app links the upstream GStreamer iOS framework and initializes its
// static plugins before opening a player. Each registration owns a texture.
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
    std::memcpy(dest + stride * y, frame->pixels.data() + row * y, row);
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
  [_textures unregisterTexture:_textureId];
  _texture = nil;
}

- (void)detachFromEngineForRegistrar:(NSObject<FlutterPluginRegistrar>*)registrar {
  [self close];
}

- (void)handleMethodCall:(FlutterMethodCall*)call result:(FlutterResult)result {
  if ([call.method isEqualToString:@"open"]) {
    if (_texture) {
      result([FlutterError errorWithCode:@"busy" message:@"Close the existing player" details:nil]);
      return;
    }
    _texture = [[StreamTexture alloc] init];
    _textureId = [_textures registerTexture:_texture];
    id<FlutterTextureRegistry> registry = _textures;
    const int64_t textureId = _textureId;
    const auto error = _texture->player.Start(
        [call.arguments[@"audio"] boolValue], [call.arguments[@"software"] boolValue],
        [registry, textureId]() { [registry textureFrameAvailable:textureId]; });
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
