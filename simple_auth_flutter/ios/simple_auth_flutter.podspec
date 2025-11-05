Pod::Spec.new do |s|
  s.name             = 'simple_auth_flutter'
  s.version          = '0.0.1'
  s.summary          = 'SimpleAuth plugin for Flutter (modernized for iOS 18)'
  s.description      = 'Updated version of simple_auth_flutter compatible with iOS 18 and Flutter 3.27.4'
  s.homepage         = 'https://bitverse.io'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Bitverse' => 'support@bitverse.io' }
  s.source           = { :path => '.' }

  s.source_files = 'Classes/**/*.{h,m}'
  s.public_header_files = 'Classes/**/*.h'

  s.dependency 'Flutter'

  # ✅ 必须使用强依赖
  s.frameworks = 'SafariServices', 'AuthenticationServices'

  # ✅ iOS 18 环境最低要求 iOS 12+
  s.ios.deployment_target = '12.0'
end
