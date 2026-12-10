import Foundation

/// 拿本机 Wi-Fi 地址与掩码，帮用户确认「手机和电脑在同一网段」。
///
/// 排障时最常见的两个错误：填了电脑的 127.0.0.1、或者手机连着 5G 而电脑连着 Wi-Fi。
/// 这里把手机自己的地址和真实网段算出来，和用户填的地址一比就知道。
///
/// 注意不能只比较前三段：企业/校园网常见 /16（`10.202.26.51/16`），
/// 手机可能是 `10.202.31.7`，前三段不同但其实同网段。所以这里按 `ifa_netmask` 算。
enum NetworkInfo {
    struct InterfaceAddress {
        let address: String
        let prefixLength: Int

        var display: String {
            return "\(address)/\(prefixLength)"
        }
    }

    static func wifiAddress() -> InterfaceAddress? {
        var result: InterfaceAddress?
        var ifaddrPointer: UnsafeMutablePointer<ifaddrs>?

        guard getifaddrs(&ifaddrPointer) == 0, let first = ifaddrPointer else {
            return nil
        }
        defer { freeifaddrs(ifaddrPointer) }

        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let current = pointer {
            let interface = current.pointee
            defer { pointer = interface.ifa_next }

            guard let socketAddress = interface.ifa_addr else { continue }
            guard socketAddress.pointee.sa_family == UInt8(AF_INET) else { continue }

            let name = String(cString: interface.ifa_name)
            guard name == "en0" || name == "en1" else { continue }

            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let status = getnameinfo(
                socketAddress,
                socklen_t(socketAddress.pointee.sa_len),
                &host,
                socklen_t(host.count),
                nil,
                0,
                NI_NUMERICHOST
            )
            guard status == 0 else { continue }

            let value = String(cString: host)
            guard !value.isEmpty, value != "0.0.0.0" else { continue }

            let prefix = interface.ifa_netmask.map { prefixLength(from: $0) } ?? 24
            result = InterfaceAddress(address: value, prefixLength: prefix)
            break
        }
        return result
    }

    /// 合法掩码是连续的 1，直接数 1 的个数就是前缀长度。
    private static func prefixLength(from netmask: UnsafeMutablePointer<sockaddr>) -> Int {
        guard netmask.pointee.sa_family == UInt8(AF_INET) else { return 24 }
        let raw = UnsafeRawPointer(netmask).assumingMemoryBound(to: sockaddr_in.self)
        return Int(raw.pointee.sin_addr.s_addr.nonzeroBitCount)
    }

    /// `10.202.26.51` + 16 → `10.202.0.0/16`
    static func networkPrefix(_ address: String, prefixLength: Int) -> String? {
        let octets = address.split(separator: ".").compactMap { UInt32($0) }
        guard octets.count == 4, prefixLength >= 0, prefixLength <= 32 else { return nil }

        let value = (octets[0] << 24) | (octets[1] << 16) | (octets[2] << 8) | octets[3]
        let mask: UInt32 = prefixLength == 0 ? 0 : UInt32.max << (32 - UInt32(prefixLength))
        let network = value & mask
        let a = (network >> 24) & 255
        let b = (network >> 16) & 255
        let c = (network >> 8) & 255
        let d = network & 255
        return "\(a).\(b).\(c).\(d)/\(prefixLength)"
    }
}
