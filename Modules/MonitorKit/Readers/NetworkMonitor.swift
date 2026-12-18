import Darwin
import Foundation

public struct NetworkSpeed: Sendable, Equatable {
    public let uploadBytesPerSec: Double
    public let downloadBytesPerSec: Double
}

/// Samples live network throughput using getifaddrs with a fixed 60-point ring buffer.
public final class NetworkMonitor: @unchecked Sendable {
    private var prevInBytes: UInt64 = 0
    private var prevOutBytes: UInt64 = 0
    private var prevTimestamp: CFAbsoluteTime = 0
    private var initialized = false

    private let capacity = 60
    private var uploadHistory: [Double]
    private var downloadHistory: [Double]

    public init() {
        self.uploadHistory = Array(repeating: 0, count: 60)
        self.downloadHistory = Array(repeating: 0, count: 60)
    }

    public func sample() -> (current: NetworkSpeed, uploadHistory: [Double], downloadHistory: [Double]) {
        let now = CFAbsoluteTimeGetCurrent()
        let (inBytes, outBytes) = readInterfaceTotals()

        defer {
            prevInBytes = inBytes
            prevOutBytes = outBytes
            prevTimestamp = now
            initialized = true
        }

        guard initialized, now > prevTimestamp else {
            return (NetworkSpeed(uploadBytesPerSec: 0, downloadBytesPerSec: 0), uploadHistory, downloadHistory)
        }

        let dt = now - prevTimestamp
        let dIn = inBytes >= prevInBytes ? Double(inBytes - prevInBytes) : 0
        let dOut = outBytes >= prevOutBytes ? Double(outBytes - prevOutBytes) : 0

        let speed = NetworkSpeed(
            uploadBytesPerSec: dOut / dt,
            downloadBytesPerSec: dIn / dt
        )

        uploadHistory.removeFirst()
        uploadHistory.append(speed.uploadBytesPerSec)
        downloadHistory.removeFirst()
        downloadHistory.append(speed.downloadBytesPerSec)

        return (speed, uploadHistory, downloadHistory)
    }

    private func readInterfaceTotals() -> (UInt64, UInt64) {
        if let totals = readInterfaceTotals64() {
            return totals
        }
        return readInterfaceTotalsFallback()
    }

    /// Reads 64-bit interface byte counters via sysctl(NET_RT_IFLIST2) to avoid 32-bit 4 GiB wrap-around.
    private func readInterfaceTotals64() -> (UInt64, UInt64)? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var len: size_t = 0
        guard sysctl(&mib, 6, nil, &len, nil, 0) == 0, len > 0 else {
            return nil
        }

        var buffer = [UInt8](repeating: 0, count: len)
        guard sysctl(&mib, 6, &buffer, &len, nil, 0) == 0 else {
            return nil
        }

        var totalIn: UInt64 = 0
        var totalOut: UInt64 = 0

        buffer.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= len {
                let ptr = base.advanced(by: offset)
                let ifm = ptr.assumingMemoryBound(to: if_msghdr.self).pointee
                let msgLen = Int(ifm.ifm_msglen)
                guard msgLen > 0, offset + msgLen <= len else { break }

                if Int32(ifm.ifm_type) == RTM_IFINFO2,
                   msgLen >= MemoryLayout<if_msghdr2>.stride {
                    let ifm2 = ptr.assumingMemoryBound(to: if_msghdr2.self).pointee
                    let flags = ifm2.ifm_flags
                    let isUpAndRunning = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0 && (flags & IFF_LOOPBACK) == 0
                    if isUpAndRunning, let name = interfaceName(from: ptr, msgLen: msgLen),
                       name.hasPrefix("en") || name.hasPrefix("pdp_ip") {
                        totalIn &+= ifm2.ifm_data.ifi_ibytes
                        totalOut &+= ifm2.ifm_data.ifi_obytes
                    }
                }
                offset += msgLen
            }
        }

        return (totalIn, totalOut)
    }

    private func interfaceName(from msgPtr: UnsafeRawPointer, msgLen: Int) -> String? {
        let sdlOffset = MemoryLayout<if_msghdr2>.stride
        guard msgLen >= sdlOffset + MemoryLayout<sockaddr_dl>.size,
              let dataFieldOffset = MemoryLayout<sockaddr_dl>.offset(of: \.sdl_data) else {
            return nil
        }
        let sdlPtr = msgPtr.advanced(by: sdlOffset)
        let sdl = sdlPtr.assumingMemoryBound(to: sockaddr_dl.self).pointee
        guard sdl.sdl_family == UInt8(AF_LINK) else { return nil }
        let nameLen = Int(sdl.sdl_nlen)
        guard nameLen > 0, sdlOffset + dataFieldOffset + nameLen <= msgLen else { return nil }

        let nameStart = sdlPtr.advanced(by: dataFieldOffset).assumingMemoryBound(to: UInt8.self)
        let bytes = UnsafeBufferPointer(start: nameStart, count: nameLen)
        return String(bytes: bytes, encoding: .utf8)
    }

    private func readInterfaceTotalsFallback() -> (UInt64, UInt64) {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else {
            return (0, 0)
        }
        defer { freeifaddrs(first) }

        var totalIn: UInt64 = 0
        var totalOut: UInt64 = 0

        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }

            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0,
                  (flags & IFF_RUNNING) != 0,
                  (flags & IFF_LOOPBACK) == 0,
                  let addr = current.pointee.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_LINK),
                  let data = current.pointee.ifa_data else {
                continue
            }

            let name = String(cString: current.pointee.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("pdp_ip") else { continue }

            let ifData = data.assumingMemoryBound(to: if_data.self).pointee
            totalIn &+= UInt64(ifData.ifi_ibytes)
            totalOut &+= UInt64(ifData.ifi_obytes)
        }

        return (totalIn, totalOut)
    }
}
