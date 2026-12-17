source 'https://cdn.cocoapods.org/'

platform :ios, '12.0'

use_frameworks!
inhibit_all_warnings!

target 'Chats' do
  # MatrixSDK 0.23.19 adalah versi terakhir yang mendukung iOS 11/12 secara native
  # sekaligus sudah membawa patch keamanan CVE-2022-39255 & CVE-2022-39257 + OLMKit E2EE.
  pod 'MatrixSDK', '0.23.19'
  # SDWebImage + WebPCoder untuk stiker WebP (statis & animasi) dan GIF di iOS 12
  pod 'SDWebImage', '~> 5.19'
  pod 'SDWebImageWebPCoder'
end

post_install do |installer|
  installer.pods_project.targets.each do |target|
    target.build_configurations.each do |config|
      # Pastikan semua Pod menargetkan iOS 12.0 (kompatibel iPhone 5s)
      config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '12.0'
      config.build_settings['ENABLE_BITCODE'] = 'NO'
      config.build_settings['CODE_SIGNING_ALLOWED'] = 'NO'

      # Relaksasi warning/error Clang C/C++ agar library lawas (OLMKit, Realm, AFNetworking)
      # tetap bisa dikompilasi di Xcode 16+ pada GitHub Actions macos-15.
      config.build_settings['GCC_TREAT_WARNINGS_AS_ERRORS'] = 'NO'
      config.build_settings['GCC_WARN_INHIBIT_ALL_WARNINGS'] = 'YES'
      config.build_settings['CLANG_WARN_STRICT_PROTOTYPES'] = 'NO'
      config.build_settings['WARNING_CFLAGS'] = ['$(inherited)', '-Wno-nullability-completeness', '-Wno-error']
      config.build_settings['OTHER_CFLAGS'] = '$(inherited) -Wno-error=implicit-function-declaration -Wno-error=int-conversion -Wno-error=incompatible-pointer-types'
      config.build_settings['OTHER_CPLUSPLUSFLAGS'] = '$(inherited) -Wno-error'
      config.build_settings['OTHER_SWIFT_FLAGS'] = ['$(inherited)', '-Xcc', '-Wno-nullability-completeness']
    end

    if target.respond_to?(:product_type) && target.product_type == 'com.apple.product-type.bundle'
      target.build_configurations.each do |config|
        config.build_settings['CODE_SIGNING_ALLOWED'] = 'NO'
      end
    end
  end

  # Patch bug C++ di OLMKit/include/olm/list.hh agar lolos Clang Xcode 16+
  olm_list_hh = File.join(installer.sandbox.root, 'OLMKit/include/olm/list.hh')
  if File.exist?(olm_list_hh)
    File.chmod(0644, olm_list_hh)
    content = File.read(olm_list_hh)
    patched = content
      .gsub('T * const other_pos = other._data;', 'T const * other_pos = other._data;')
      .gsub('*this_pos = *other;', '*this_pos = *other_pos;')
    File.write(olm_list_hh, patched) if patched != content
  end
end
