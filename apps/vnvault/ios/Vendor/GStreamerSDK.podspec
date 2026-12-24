Pod::Spec.new do |s|
  s.name = 'GStreamerSDK'
  s.version = '1.28.10'
  s.summary = 'Static GStreamer iOS SDK for VNVault'
  s.homepage = 'https://gstreamer.freedesktop.org/'
  s.license = { :type => 'LGPL-2.1-or-later' }
  s.author = 'GStreamer contributors'
  s.source = { :http => 'https://gstreamer.freedesktop.org/data/pkg/ios/1.28.10/gstreamer-1.28.10-xcframework.tar.xz' }
  s.platform = :ios, '17.0'
  s.vendored_frameworks = 'GStreamer.xcframework'
  s.frameworks = %w[Accelerate AssetsLibrary AudioToolbox AVFoundation CoreAudio CoreFoundation CoreGraphics CoreMedia CoreVideo Foundation IOSurface Metal QuartzCore Security SystemConfiguration UIKit VideoToolbox]
  s.libraries = %w[bz2 c++ iconv resolv xml2 z]
end
