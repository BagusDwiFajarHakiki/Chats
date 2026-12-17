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

  # Patch MatrixSDK 0.23.19 SAS verification agar kompatibel penuh dengan Beeper modern:
  # 1) Dukung MAC hkdf-hmac-sha256.v2 & org.matrix.msc3783.hkdf-hmac-sha256 via OLMKit calculateMacFixedBase64
  sas_tx_m = File.join(installer.sandbox.root, 'MatrixSDK/MatrixSDK/Crypto/Verification/Transactions/SAS/MXSASTransaction.m')
  if File.exist?(sas_tx_m)
    File.chmod(0644, sas_tx_m)
    content = File.read(sas_tx_m)
    patched = content
      .gsub(
        'kKnownMacs = @[MXKeyVerificationSASMacSha256, MXKeyVerificationSASMacSha256LongKdf];',
        'kKnownMacs = @[@"hkdf-hmac-sha256.v2", @"org.matrix.msc3783.hkdf-hmac-sha256", MXKeyVerificationSASMacSha256, MXKeyVerificationSASMacSha256LongKdf];'
      )
      .gsub(
        /else\s+if\s*\(\[_accepted\.messageAuthenticationCode\s+isEqualToString:MXKeyVerificationSASMacSha256\]\)\s*\{\s*macUsingAgreedMethod\s*=\s*\[_olmSAS\s+calculateMac:message\s+info:info\s+error:&error\];\s*\}/m,
        "else if ([_accepted.messageAuthenticationCode isEqualToString:@\"hkdf-hmac-sha256.v2\"]\n             || [_accepted.messageAuthenticationCode isEqualToString:@\"org.matrix.msc3783.hkdf-hmac-sha256\"])\n    {\n        macUsingAgreedMethod = [_olmSAS calculateMacFixedBase64:message info:info error:&error];\n    }\n    else if ([_accepted.messageAuthenticationCode isEqualToString:MXKeyVerificationSASMacSha256])\n    {\n        macUsingAgreedMethod = [_olmSAS calculateMac:message info:info error:&error];\n    }"
      )
    File.write(sas_tx_m, patched) if patched != content
  end

  # 2) Izinkan SAS start dari Beeper yang hanya mengirim emoji atau hanya hkdf-hmac-sha256.v2
  sas_start_m = File.join(installer.sandbox.root, 'MatrixSDK/MatrixSDK/Crypto/Verification/JSONModels/MXSASKeyVerificationStart.m')
  if File.exist?(sas_start_m)
    File.chmod(0644, sas_start_m)
    content = File.read(sas_start_m)
    patched = content.gsub(
      /\|\|\s*\(\[_messageAuthenticationCodes\s+containsObject:MXKeyVerificationSASMacSha256\]\s*==\s*NO\s*&&\s*\[_messageAuthenticationCodes\s+containsObject:MXKeyVerificationSASMacSha256LongKdf\]\s*==\s*NO\)[^\n]*\n\s*\|\|\s*_shortAuthenticationString\.count\s*==\s*0\s*\n\s*\|\|\s*\[_shortAuthenticationString\s+containsObject:MXKeyVerificationSASModeDecimal\]\s*==\s*NO\)/m,
      "|| ([_messageAuthenticationCodes containsObject:@\"hkdf-hmac-sha256.v2\"] == NO\n            && [_messageAuthenticationCodes containsObject:@\"org.matrix.msc3783.hkdf-hmac-sha256\"] == NO\n            && [_messageAuthenticationCodes containsObject:MXKeyVerificationSASMacSha256] == NO\n            && [_messageAuthenticationCodes containsObject:MXKeyVerificationSASMacSha256LongKdf] == NO)\n        || _shortAuthenticationString.count == 0\n        || ([_shortAuthenticationString containsObject:MXKeyVerificationSASModeDecimal] == NO\n            && [_shortAuthenticationString containsObject:MXKeyVerificationSASModeEmoji] == NO))"
    )
    File.write(sas_start_m, patched) if patched != content
  end

  incoming_sas_m = File.join(installer.sandbox.root, 'MatrixSDK/MatrixSDK/Crypto/Verification/Transactions/SAS/MXIncomingSASTransaction.m')
  if File.exist?(incoming_sas_m)
    File.chmod(0644, incoming_sas_m)
    content = File.read(incoming_sas_m)
    patched = content
      .gsub(
        /if\s*\(!\[self\.startContent\.method\s+isEqualToString:MXKeyVerificationMethodSAS\]\s*\n\s*\|\|\s*!\[self\.startContent\.shortAuthenticationString\s+containsObject:MXKeyVerificationSASModeDecimal\]\)/m,
        "if (![self.startContent.method isEqualToString:MXKeyVerificationMethodSAS]\n            || (![self.startContent.shortAuthenticationString containsObject:MXKeyVerificationSASModeDecimal]\n                && ![self.startContent.shortAuthenticationString containsObject:MXKeyVerificationSASModeEmoji]))"
      )
      .gsub(
        /if\s*\(acceptContent\.isValid\)\s*\{\s*\[self\s+sendToOther:kMXEventTypeStringKeyVerificationAccept\s+content:acceptContent\.JSONDictionary\s+success:\^\{\s*self\.state\s*=\s*MXSASTransactionStateWaitForPartnerKey;\s*\}/m,
        "if (acceptContent.isValid)\n    {\n        self.state = MXSASTransactionStateWaitForPartnerKey;\n        [self sendToOther:kMXEventTypeStringKeyVerificationAccept content:acceptContent.JSONDictionary success:^{\n        }"
      )
      .gsub(
        /MXWeakify\(self\);\s*\[self\s+sendToOther:kMXEventTypeStringKeyVerificationKey\s+content:bobKeyContent\.JSONDictionary\s+success:\^\{\s*MXStrongifyAndReturnIfNil\(self\);\s*self\.sasBytes\s*=\s*\[self\s+generateSasBytesWithTheirPublicKey:keyContent\.key\s+requestingDevice:self\.otherDevice\s+sasPublicKey:keyContent\.key\s+otherDevice:self\.manager\.crypto\.myDevice\s+otherSasPublicKey:self\.olmSAS\.publicKey\];[\s\S]*?self\.state\s*=\s*MXSASTransactionStateShowSAS;\s*\}/m,
        "self.sasBytes = [self generateSasBytesWithTheirPublicKey:keyContent.key requestingDevice:self.otherDevice sasPublicKey:keyContent.key otherDevice:self.manager.crypto.myDevice otherSasPublicKey:self.olmSAS.publicKey];\n    self.state = MXSASTransactionStateShowSAS;\n    MXWeakify(self);\n    [self sendToOther:kMXEventTypeStringKeyVerificationKey content:bobKeyContent.JSONDictionary success:^{\n    }"
      )
    File.write(incoming_sas_m, patched) if patched != content
  end

  outgoing_sas_m = File.join(installer.sandbox.root, 'MatrixSDK/MatrixSDK/Crypto/Verification/Transactions/SAS/MXOutgoingSASTransaction.m')
  if File.exist?(outgoing_sas_m)
    File.chmod(0644, outgoing_sas_m)
    content = File.read(outgoing_sas_m)
    patched = content.gsub(
      /\[self\s+sendToOther:kMXEventTypeStringKeyVerificationKey\s+content:keyContent\.JSONDictionary\s+success:\^\{\s*self\.state\s*=\s*MXSASTransactionStateWaitForPartnerKey;\s*\}/m,
      "self.state = MXSASTransactionStateWaitForPartnerKey;\n    [self sendToOther:kMXEventTypeStringKeyVerificationKey content:keyContent.JSONDictionary success:^{\n    }"
    )
    File.write(outgoing_sas_m, patched) if patched != content
  end

  # 3) Tie-breaker standar Matrix saat kedua perangkat mengirim start bersamaan + bersihkan transaksi usang
  kvm_m = File.join(installer.sandbox.root, 'MatrixSDK/MatrixSDK/Crypto/Verification/MXKeyVerificationManager.m')
  if File.exist?(kvm_m)
    File.chmod(0644, kvm_m)
    content = File.read(kvm_m)
    new_conflict = <<~'OBJC'.chomp
      if (existingTransaction)
      {
          if ([existingTransaction isKindOfClass:MXOutgoingSASTransaction.class]
              && [existingTransaction.transactionId isEqualToString:keyVerificationStart.transactionId])
          {
              NSString *myUser = self.crypto.mxSession.myUserId ?: @"";
              NSString *myDev = self.crypto.myDevice.deviceId ?: @"";
              NSComparisonResult userCmp = [myUser compare:event.sender ?: @""];
              NSComparisonResult cmp = (userCmp != NSOrderedSame) ? userCmp : [myDev compare:keyVerificationStart.fromDevice ?: @""];
              if (cmp == NSOrderedAscending)
              {
                  MXLogDebug(@"[MXKeyVerification] handleStartEvent: tie-breaker keeps outgoing start");
                  return;
              }
              MXLogDebug(@"[MXKeyVerification] handleStartEvent: tie-breaker drops outgoing start in favor of incoming");
              [self removeTransactionWithTransactionId:existingTransaction.transactionId];
          }
          else
          {
              MXLogDebug(@"[MXKeyVerification] handleStartEvent: replacing stale existing transaction");
              [self removeTransactionWithTransactionId:existingTransaction.transactionId];
          }
      }

      NSArray<id<MXKeyVerificationTransaction>> *transactionsWithUser = [[self transactionsWithUser:event.sender] copy];
      for (id<MXKeyVerificationTransaction> prevTx in transactionsWithUser)
      {
          if ([prevTx conformsToProtocol:@protocol(MXSASTransaction)])
          {
              MXSASTransactionState st = ((id<MXSASTransaction>)prevTx).state;
              if (st == MXSASTransactionStateVerified
                  || st == MXSASTransactionStateCancelled
                  || st == MXSASTransactionStateCancelledByMe
                  || st == MXSASTransactionStateError)
              {
                  [self removeTransactionWithTransactionId:prevTx.transactionId];
              }
          }
      }
      transactionsWithUser = [self transactionsWithUser:event.sender];
      if (transactionsWithUser.count)
      {
          MXLogDebug(@"[MXKeyVerification] handleStartEvent: already existing active transaction with the user. Cancel both");
          [transactionsWithUser[0] cancelWithCancelCode:MXTransactionCancelCode.invalidMessage];
          [self cancelTransactionFromStartEvent:event code:MXTransactionCancelCode.invalidMessage];
          return;
      }
    OBJC
    patched = content.gsub(
      /if\s*\(existingTransaction\)\s*\{[^}]*\}\s*\/\/[^\n]*\n\s*NSArray<id<MXKeyVerificationTransaction>>\s*\*transactionsWithUser\s*=\s*\[self\s+transactionsWithUser:event\.sender\];\s*if\s*\(transactionsWithUser\.count\)\s*\{[^}]*\}/m,
      new_conflict
    )
    File.write(kvm_m, patched) if patched != content
  end
end
