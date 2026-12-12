Pod::Spec.new do |s|
  s.name             = 'theaver_asr_native'
  s.version          = '0.1.0'
  s.summary          = 'Static on-device speech recognition engine (tinyasr + tinylid, GPL-3.0-or-later) for Theaver iOS.'
  s.homepage         = 'https://theaver.app'
  s.license          = { :type => 'GPL-3.0-or-later' }
  s.author           = { 'Theaver' => 'dev@theaver.app' }
  s.source           = { :path => '.' }
  s.platform         = :ios, '14.0'
  s.vendored_libraries = 'libtheaver_asr.a'
  # Preserve all C-ABI symbols (`theaver_asr_*`, `theaver_lid_*`) for Dart FFI DynamicLibrary.process().
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386 x86_64 arm64',
  }
  s.user_target_xcconfig = {
    'OTHER_LDFLAGS' => '$(inherited) -force_load "${SRCROOT}/theaver_asr_native/libtheaver_asr.a"',
  }
end
