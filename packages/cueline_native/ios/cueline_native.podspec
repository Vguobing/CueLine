#
# CueLine 原生插件（iOS）— CocoaPods 兼容清单（Flutter 默认走 SPM：ios/cueline_native/Package.swift）
#
Pod::Spec.new do |s|
  s.name             = 'cueline_native'
  s.version          = '0.1.0'
  s.summary          = 'CueLine native camera, beauty, recording and speech plugins (reuses the iOS reference app Swift code).'
  s.description      = <<-DESC
CueLine 原生插件（iOS）：相机预览/录制/暂停继续/拍照/美颜滤镜（复刻参照版 BeautyCaptureEngine）与 SFSpeechRecognizer 端侧识别。
                       DESC
  s.homepage         = 'https://github.com/Vguobing/CueLine'
  s.license          = { :type => 'Proprietary', :text => 'CueLine' }
  s.author           = { 'CueLine' => 'cueline@local' }
  s.source           = { :path => '.' }
  s.source_files = 'cueline_native/Sources/cueline_native/**/*.swift'
  s.dependency 'Flutter'
  s.platform = :ios, '17.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
  s.swift_version = '5.0'
end
