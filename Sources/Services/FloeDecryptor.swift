import Foundation
import CommonCrypto

/// Minimal iOS 12-compatible FLOE (MSC4571 / C2SP) decryptor using CommonCrypto.
/// Uses HKDF-SHA384 for per-segment key derivation and AES-256-CTR (GCM counter block 2)
/// to decrypt AES-256-GCM FLOE segments without requiring iOS 13+ CryptoKit.
enum FloeDecryptor {
    static func decrypt(ciphertext: Data, headerBase64: String, keyBase64: String) -> (Data?, String?) {
        guard let header = decodeBase64URL(headerBase64), header.count >= 74 else {
            return (nil, "FLOE: header invalid")
        }
        guard let baseKey = decodeBase64URL(keyBase64), baseKey.count == 32 else {
            return (nil, "FLOE: key invalid")
        }

        // Header layout: params (10 bytes) | iv (32 bytes) | headerTag (32 bytes)
        let paramsBytes = [UInt8](header[0..<10])
        let aeadId = paramsBytes[0]
        let hashId = paramsBytes[1]
        guard aeadId == 0 && hashId == 0 else {
            return (nil, "FLOE: unsupported aead=\(aeadId) hash=\(hashId)")
        }
        let segSize = Int(readUInt32BE(paramsBytes, at: 2))
        let iv = Data(header[10..<42])
        let headerLen = 74
        let body = ciphertext.count >= headerLen && ciphertext.prefix(10) == header.prefix(10)
            ? Data(ciphertext.dropFirst(headerLen))
            : ciphertext

        let nonce = Data(repeating: 0, count: 12)
        let tagLen = 16
        let headerBytesLen = 4
        let minSegOverhead = headerBytesLen + tagLen

        guard segSize > minSegOverhead else {
            return (nil, "FLOE: bad segSize=\(segSize)")
        }

        var output = Data()
        var offset = 0
        var segIndex: UInt64 = 0

        while offset < body.count {
            let remaining = body.count - offset
            let isLast = remaining <= segSize
            let segLen = isLast ? remaining : segSize
            guard segLen >= minSegOverhead else {
                return (nil, "FLOE: short seg \(segLen)")
            }

            let segData = [UInt8](body[offset..<(offset + segLen)])
            let encPayloadLen = segLen - headerBytesLen - tagLen
            let encPayload = Data(segData[headerBytesLen..<(headerBytesLen + encPayloadLen)])

            var info = Data("MESSAGE_KEY:".utf8)
            info.append(contentsOf: uint64BE(segIndex))
            info.append(isLast ? 1 : 0)

            let segKey = floeKDF(key: baseKey, iv: iv, info: info, length: 32)
            guard let plain = aes256GCMCounterDecrypt(data: encPayload, key: segKey, nonce: nonce) else {
                return (nil, "FLOE: aes fail seg=\(segIndex)")
            }

            output.append(plain)
            offset += segLen
            segIndex += 1
        }

        return (output, nil)
    }

    private static func floeKDF(key: Data, iv: Data, info: Data, length: Int) -> Data {
        var prk = Data()
        prk.append(iv)
        prk.append(info)
        return hkdfExpandSHA384(prk: key, info: prk, length: length)
    }

    private static func hkdfExpandSHA384(prk: Data, info: Data, length: Int) -> Data {
        let hashLen = Int(CC_SHA384_DIGEST_LENGTH)
        var okm = Data()
        var t = Data()
        var counter: UInt8 = 1
        while okm.count < length {
            var input = Data()
            input.append(t)
            input.append(info)
            input.append(counter)
            t = hmacSHA384(key: prk, data: input)
            okm.append(t)
            counter &+= 1
            if okm.count >= hashLen * 255 { break }
        }
        return Data(okm.prefix(length))
    }

    private static func hmacSHA384(key: Data, data: Data) -> Data {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA384_DIGEST_LENGTH))
        key.withUnsafeBytes { keyPtr in
            data.withUnsafeBytes { dataPtr in
                CCHmac(
                    CCHmacAlgorithm(kCCHmacAlgSHA384),
                    keyPtr.baseAddress,
                    key.count,
                    dataPtr.baseAddress,
                    data.count,
                    &digest
                )
            }
        }
        return Data(digest)
    }

    private static func aes256GCMCounterDecrypt(data: Data, key: Data, nonce: Data) -> Data? {
        // Standard GCM initial counter block for ciphertext is J0 + 1 = nonce(12) || 0x00000002
        var counterBlock = Data(nonce.prefix(12))
        counterBlock.append(contentsOf: [0x00, 0x00, 0x00, 0x02])

        var cryptor: CCCryptorRef?
        let createStatus = key.withUnsafeBytes { keyPtr in
            counterBlock.withUnsafeBytes { ivPtr in
                CCCryptorCreateWithMode(
                    CCOperation(kCCDecrypt),
                    CCMode(kCCModeCTR),
                    CCAlgorithm(kCCAlgorithmAES),
                    CCPadding(ccNoPadding),
                    ivPtr.baseAddress,
                    keyPtr.baseAddress,
                    key.count,
                    nil,
                    0,
                    0,
                    CCModeOptions(kCCModeOptionCTR_BE),
                    &cryptor
                )
            }
        }
        guard createStatus == kCCSuccess, let cryptorRef = cryptor else {
            return nil
        }
        defer { CCCryptorRelease(cryptorRef) }

        let outputCapacity = data.count + kCCBlockSizeAES128
        var output = Data(count: outputCapacity)
        var outLen: size_t = 0
        let updateStatus = output.withUnsafeMutableBytes { outPtr in
            data.withUnsafeBytes { inPtr in
                CCCryptorUpdate(cryptorRef, inPtr.baseAddress, data.count, outPtr.baseAddress, outputCapacity, &outLen)
            }
        }
        guard updateStatus == kCCSuccess else { return nil }
        output.count = outLen
        return output
    }

    private static func decodeBase64URL(_ string: String) -> Data? {
        var b64 = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = b64.count % 4
        if rem != 0 {
            b64 += String(repeating: "=", count: 4 - rem)
        }
        return Data(base64Encoded: b64)
    }

    private static func readUInt32BE(_ bytes: [UInt8], at idx: Int) -> UInt32 {
        return (UInt32(bytes[idx]) << 24)
            | (UInt32(bytes[idx + 1]) << 16)
            | (UInt32(bytes[idx + 2]) << 8)
            | UInt32(bytes[idx + 3])
    }

    private static func uint64BE(_ value: UInt64) -> [UInt8] {
        return (0..<8).map { UInt8((value >> ((7 - $0) * 8)) & 0xFF) }
    }
}
