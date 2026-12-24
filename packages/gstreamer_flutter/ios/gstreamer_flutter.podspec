Pod::Spec.new do |s|
  s.name = 'gstreamer_flutter'
  s.version = '0.1.0'
  s.summary = 'VNVault live packet player'
  s.homepage = 'https://github.com/AokazeNozomi/vnvault'
  s.author = 'VNVault contributors'
  s.source = { :path => '.' }
  s.license = { :type => 'Unspecified' }
  s.source_files = 'Classes/**/*.{h,mm}'
  s.dependency 'Flutter'
  s.platform = :ios, '17.0'
  s.frameworks = 'CoreVideo', 'VideoToolbox', 'CoreMedia', 'AudioToolbox', 'AVFoundation'
  s.libraries = 'c++'
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'CLANG_CXX_LANGUAGE_STANDARD' => 'c++17',
    'HEADER_SEARCH_PATHS' => '$(inherited) "$(GST_IOS_FRAMEWORK)/Headers"',
    'FRAMEWORK_SEARCH_PATHS' => '$(inherited) "$(GST_IOS_FRAMEWORK)/.."'
  }
end
