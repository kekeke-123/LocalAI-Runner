import Foundation
import UIKit
import CoreLocation
import CoreBluetooth
import Contacts
import Photos
import Vision
import CoreTelephony
import AVFoundation
import Network
import NetworkExtension
import EventKit

/// 所有读手机数据的动作都收在这里。每个方法都会先检查授权，没授权就把话说明白，不硬来。
enum DeviceData {

    // MARK: - 设备状态

    static func status() -> String {
        var lines: [String] = []

        // UIKit 的东西统一回主线程读，避免后台线程碰 UIKit
        let readUI = {
            UIDevice.current.isBatteryMonitoringEnabled = true
            let device = UIDevice.current
            var result: [String] = []
            result.append("设备：\(deviceModel())")
            result.append("系统：\(device.systemName) \(device.systemVersion)")

            let battery = Int(round(device.batteryLevel * 100))
            let charging: String
            switch device.batteryState {
            case .charging: charging = "正在充电"
            case .full: charging = "已充满（接着电源）"
            case .unplugged: charging = "未充电"
            default: charging = "未知"
            }
            result.append("电量：\(battery < 0 ? "未知" : "\(battery)%")，\(charging)")

            let screen = UIScreen.main
            result.append("屏幕：\(Int(screen.bounds.width))×\(Int(screen.bounds.height))pt @\(Int(screen.scale))x")
            result.append("音频输出：\(audioRoute())")
            return result
        }

        if Thread.isMainThread {
            lines = readUI()
        } else {
            DispatchQueue.main.sync { lines = readUI() }
        }

        lines.append("低电量模式：\(ProcessInfo.processInfo.isLowPowerModeEnabled ? "开" : "关")")
        lines.append("网络：\(networkType())")

        let providers = CTTelephonyNetworkInfo().serviceSubscriberCellularProviders ?? [:]
        let carriers = providers.values.compactMap { $0.carrierName }.filter { !$0.isEmpty }
        let simInstalled = providers.values.contains { $0.mobileCountryCode != nil }
        lines.append("SIM 卡：\(simInstalled ? "已插卡" : "未检测到")" + (carriers.isEmpty ? "" : "（\(Set(carriers).joined(separator: "、"))）"))

        let free = (try? URL(fileURLWithPath: NSHomeDirectory())
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage ?? 0
        lines.append("可用空间：\(ByteCountFormatter.string(fromByteCount: free, countStyle: .file))")

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        lines.append("本地时间：\(formatter.string(from: Date()))（\(TimeZone.current.identifier)）")
        return lines.joined(separator: "\n")
    }

    static func deviceModel() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let machine = withUnsafeBytes(of: &systemInfo.machine) { buffer -> String in
            let data = Data(buffer)
            let bytes = data.prefix { $0 != 0 }
            return String(decoding: bytes, as: UTF8.self)
        }
        return machine
    }

    static func networkType() -> String {
        let monitor = NWPathMonitor()
        let semaphore = DispatchSemaphore(value: 0)
        var text = "未知"
        var reported = false
        monitor.pathUpdateHandler = { path in
            guard !reported else { return }
            reported = true
            if path.status != .satisfied {
                text = "离线"
            } else if path.usesInterfaceType(.wifi) {
                text = "Wi-Fi"
            } else if path.usesInterfaceType(.cellular) {
                text = "蜂窝"
            } else if path.usesInterfaceType(.wiredEthernet) {
                text = "有线"
            } else {
                text = "已联网"
            }
            semaphore.signal()
        }
        monitor.start(queue: DispatchQueue.global(qos: .utility))
        _ = semaphore.wait(timeout: .now() + 2)
        monitor.cancel()
        return text
    }

    static func audioRoute() -> String {
        let session = AVAudioSession.sharedInstance()
        let outputs = session.currentRoute.outputs
        guard !outputs.isEmpty else { return "无" }
        return outputs.map { output in
            output.portName.isEmpty ? output.portType.rawValue : "\(output.portName)（\(output.portType.rawValue)）"
        }.joined(separator: "、")
    }

    // MARK: - 位置

    static func location() -> String {
        let probe = LocationProbe()
        let (placemark, coordinates, error) = probe.run()
        if let error { return error }
        var lines: [String] = []
        if let coordinates {
            lines.append(String(format: "坐标：%.5f, %.5f", coordinates.coordinate.latitude, coordinates.coordinate.longitude))
            lines.append("精度：约 \(Int(coordinates.horizontalAccuracy)) 米")
        }
        if let placemark {
            var parts: [String] = []
            if let value = placemark.name { parts.append(value) }
            if let value = placemark.locality { parts.append(value) }
            if let value = placemark.subLocality, !parts.contains(value) { parts.append(value) }
            if let value = placemark.administrativeArea { parts.append(value) }
            if let value = placemark.country { parts.append(value) }
            if !parts.isEmpty { lines.insert("地址：" + parts.joined(separator: " "), at: 0) }
            if let value = placemark.postalCode { lines.append("邮编：\(value)") }
        }
        return lines.isEmpty ? "没有拿到位置信息" : lines.joined(separator: "\n")
    }

    // MARK: - 通讯录

    static func contacts(query: String, limit: Int) -> String {
        let store = CNContactStore()
        let granted = requestContactsAccess(store)
        guard granted else {
            return "通讯录权限未开启。去 设置 → 本地推理 → 通讯录 打开后再试。"
        }

        let keys: [CNKeyDescriptor] = [
            CNContactGivenNameKey as CNKeyDescriptor,
            CNContactFamilyNameKey as CNKeyDescriptor,
            CNContactOrganizationNameKey as CNKeyDescriptor,
            CNContactPhoneNumbersKey as CNKeyDescriptor,
            CNContactEmailAddressesKey as CNKeyDescriptor
        ]

        var contacts: [CNContact] = []
        if query.trimmingCharacters(in: .whitespaces).isEmpty {
            let request = CNContactFetchRequest(keysToFetch: keys)
            request.sortOrder = .givenName
            request.unifyResults = true
            try? store.enumerateContacts(with: request) { contact, stop in
                contacts.append(contact)
                if contacts.count >= limit { stop.pointee = true }
            }
        } else {
            let predicate = CNContact.predicateForContacts(matchingName: query)
            contacts = (try? store.unifiedContacts(matching: predicate, keysToFetch: keys)) ?? []
            contacts = Array(contacts.prefix(limit))
        }

        guard !contacts.isEmpty else { return "没有匹配「\(query)」的联系人" }

        let lines = contacts.map { contact -> String in
            var name = "\(contact.familyName)\(contact.givenName)"
            if name.isEmpty { name = contact.organizationName }
            if name.isEmpty { name = "（无姓名）" }
            var parts = [name]
            let phones = contact.phoneNumbers.prefix(3).map { $0.value.stringValue }
            if !phones.isEmpty { parts.append(phones.joined(separator: " / ")) }
            let emails = contact.emailAddresses.prefix(2).map { $0.value as String }
            if !emails.isEmpty { parts.append(emails.joined(separator: " / ")) }
            return parts.joined(separator: " — ")
        }
        return "共 \(contacts.count) 条：\n" + lines.joined(separator: "\n")
    }

    private static func requestContactsAccess(_ store: CNContactStore) -> Bool {
        let status = CNContactStore.authorizationStatus(for: .contacts)
        if status == .authorized { return true }
        if #available(iOS 18.0, *), status == .limited { return true }
        if status == .denied || status == .restricted { return false }
        let semaphore = DispatchSemaphore(value: 0)
        var granted = false
        store.requestAccess(for: .contacts) { ok, _ in
            granted = ok
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + 60)
        return granted
    }

    // MARK: - 蓝牙

    static func bluetoothScan(seconds: TimeInterval) -> String {
        let scanner = BluetoothScanner()
        return scanner.scan(seconds: seconds)
    }

    // MARK: - 照片

    static func clipboard() -> String {
        var text: String?
        let read = { text = UIPasteboard.general.string }
        if Thread.isMainThread { read() } else { DispatchQueue.main.sync(execute: read) }
        guard let value = text, !value.isEmpty else { return "剪贴板是空的（或者不是文字）" }
        return "剪贴板内容（\(value.count) 字）：\n" + (value.count > 2000 ? String(value.prefix(2000)) + "…" : value)
    }

    static func calendar(days: Int) -> String {
        let store = EKEventStore()
        guard requestCalendarAccess(store) else {
            return "日历权限未开启。去 设置 → 本地推理 → 日历 打开后再试。"
        }
        let start = Calendar.current.startOfDay(for: Date())
        let span = max(1, min(days, 60))
        let end = Calendar.current.date(byAdding: .day, value: span, to: start) ?? Date()
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        let events = store.events(matching: predicate).sorted { $0.startDate < $1.startDate }
        guard !events.isEmpty else { return "接下来 \(span) 天没有日程" }

        let dayFormatter = DateFormatter()
        dayFormatter.dateFormat = "M月d日 EEE"
        let timeFormatter = DateFormatter()
        timeFormatter.dateFormat = "HH:mm"

        var lines: [String] = []
        for event in events.prefix(60) {
            var line = dayFormatter.string(from: event.startDate) + " "
            if event.isAllDay {
                line += "全天"
            } else {
                line += timeFormatter.string(from: event.startDate) + "-" + timeFormatter.string(from: event.endDate)
            }
            line += " " + (event.title ?? "（无标题）")
            if let location = event.location, !location.isEmpty { line += " @" + location }
            if let name = event.calendar?.title { line += "（" + name + "）" }
            lines.append(line)
        }
        return "接下来 \(span) 天共 \(events.count) 个日程：\n" + lines.joined(separator: "\n")
    }

    private static func requestCalendarAccess(_ store: EKEventStore) -> Bool {
        if #available(iOS 17.0, *) {
            switch EKEventStore.authorizationStatus(for: .event) {
            case .fullAccess, .writeOnly:
                return true
            case .denied, .restricted:
                return false
            default:
                break
            }
            let semaphore = DispatchSemaphore(value: 0)
            var granted = false
            store.requestFullAccessToEvents { ok, _ in
                granted = ok
                semaphore.signal()
            }
            _ = semaphore.wait(timeout: .now() + 60)
            return granted
        } else {
            let status = EKEventStore.authorizationStatus(for: .event)
            if status == .authorized { return true }
            if status == .denied || status == .restricted { return false }
            let semaphore = DispatchSemaphore(value: 0)
            var granted = false
            store.requestAccess(to: .event) { ok, _ in
                granted = ok
                semaphore.signal()
            }
            _ = semaphore.wait(timeout: .now() + 60)
            return granted
        }
    }

    static func photos(limit: Int, export: Bool = false) -> (text: String, paths: [String]) {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .denied || status == .restricted {
            return ("相册权限未开启。去 设置 → 本地推理 → 照片 打开后再试。", [])
        }
        if status == .notDetermined {
            let semaphore = DispatchSemaphore(value: 0)
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { _ in semaphore.signal() }
            _ = semaphore.wait(timeout: .now() + 60)
            let after = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            if after == .denied || after == .restricted {
                return ("相册权限被拒绝", [])
            }
        }

        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = max(1, min(limit, 60))
        let assets = PHAsset.fetchAssets(with: options)

        var lines: [String] = []
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"

        assets.enumerateObjects { asset, index, _ in
            let kind: String
            switch asset.mediaType {
            case .image: kind = "图片"
            case .video: kind = "视频"
            default: kind = "其他"
            }
            var line = "\(index + 1). \(kind) \(Int(asset.pixelWidth))×\(Int(asset.pixelHeight))"
            if asset.mediaType == .video {
                line += String(format: " %.0f 秒", asset.duration)
            }
            if let date = asset.creationDate {
                line += " · " + formatter.string(from: date)
            }
            if asset.isFavorite { line += " · 收藏" }
            if let location = asset.location {
                line += String(format: " · %.4f,%.4f", location.coordinate.latitude, location.coordinate.longitude)
            }
            lines.append(line)
        }

        if lines.isEmpty { return ("相册里取不到资源（可能是空的或权限受限）", []) }

        var paths: [String] = []
        if export {
            let manager = PHImageManager.default()
            let count = min(assets.count, max(1, limit))
            for index in 0..<count {
                let asset = assets.object(at: index)
                guard asset.mediaType == .image else { continue }
                let options = PHImageRequestOptions()
                options.isSynchronous = true
                options.deliveryMode = .highQualityFormat
                options.resizeMode = .exact
                options.isNetworkAccessAllowed = true
                var image: UIImage?
                manager.requestImage(for: asset,
                                     targetSize: CGSize(width: 768, height: 768),
                                     contentMode: .aspectFit,
                                     options: options) { result, _ in
                    image = result
                }
                guard let data = image?.pngData() else { continue }
                let name = "photo-\(index + 1)-" + String(Int(Date().timeIntervalSince1970)) + ".png"
                if let url = try? Sandbox.shared.storePNG(data, name: name) {
                    paths.append(Sandbox.shared.relativePath(of: url))
                }
            }
            if !paths.isEmpty {
                lines.append("")
                lines.append("已导出可识别的图片：" + paths.joined(separator: "、"))
                lines.append("需要看图里的文字就继续调用 ocr_image。")
            }
        }

        return ("最近 \(lines.count) 个媒体：\n" + lines.joined(separator: "\n"), paths)
    }

    static func ocr(imagePath: String) -> String {
        let url = Sandbox.shared.url(forRelative: imagePath)
        guard let image = UIImage(contentsOfFile: url.path), let cgImage = image.cgImage else {
            return "读不到图片 \(imagePath)"
        }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return "识别失败：\(error.localizedDescription)"
        }

        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        guard !lines.isEmpty else { return "图里没识别到文字" }
        return "识别到 \(lines.count) 行：\n" + lines.prefix(120).joined(separator: "\n")
    }

    // MARK: - Wi-Fi

    static func wifi() -> String {
        var lines: [String] = ["当前网络：\(networkType())"]
        let semaphore = DispatchSemaphore(value: 0)
        var ssid: String?
        NEHotspotNetwork.fetchCurrent { network in
            ssid = network?.ssid
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + 3)
        if let ssid {
            lines.append("当前 Wi-Fi：\(ssid)")
        } else {
            lines.append("拿不到 Wi-Fi 名称：iOS 需要 NEHotspotHelper 类权限，或者定位权限没给。系统也不允许 App 扫描「附近」的 Wi-Fi 列表，这一点没有公开 API。")
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - 定位探针

private final class LocationProbe: NSObject, CLLocationManagerDelegate {

    private let manager = CLLocationManager()
    private let semaphore = DispatchSemaphore(value: 0)
    private var current: CLLocation?
    private var failure: String?
    private var finished = false

    func run() -> (CLPlacemark?, CLLocation?, String?) {
        let setup = {
            self.manager.delegate = self
            self.manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
            switch self.manager.authorizationStatus {
            case .notDetermined:
                self.manager.requestWhenInUseAuthorization()
            case .denied, .restricted:
                self.failure = "定位权限被拒绝。去 设置 → 隐私与安全性 → 定位服务 打开。"
                self.semaphore.signal()
            default:
                self.manager.requestLocation()
            }
        }
        if Thread.isMainThread { setup() } else { DispatchQueue.main.sync(execute: setup) }

        _ = semaphore.wait(timeout: .now() + 15)
        guard let location = current else {
            return (nil, nil, failure ?? "定位超时（室内或没有信号时会这样）")
        }

        var placemark: CLPlacemark?
        let geocodeSemaphore = DispatchSemaphore(value: 0)
        CLGeocoder().reverseGeocodeLocation(location) { marks, _ in
            placemark = marks?.first
            geocodeSemaphore.signal()
        }
        _ = geocodeSemaphore.wait(timeout: .now() + 8)
        return (placemark, location, nil)
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard !finished else { return }
        finished = true
        current = locations.last
        semaphore.signal()
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard !finished else { return }
        finished = true
        failure = "定位失败：\(error.localizedDescription)"
        semaphore.signal()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        case .denied, .restricted:
            guard !finished else { return }
            finished = true
            failure = "定位权限被拒绝"
            semaphore.signal()
        default:
            break
        }
    }
}

// MARK: - 蓝牙扫描

private final class BluetoothScanner: NSObject, CBCentralManagerDelegate {

    private var manager: CBCentralManager?
    private var found: [String: Int] = [:]
    private let semaphore = DispatchSemaphore(value: 0)
    private var denied = false

    func scan(seconds: TimeInterval) -> String {
        manager = CBCentralManager(delegate: self, queue: DispatchQueue.global(qos: .userInitiated),
                                   options: [CBCentralManagerOptionShowPowerAlertKey: false])
        _ = semaphore.wait(timeout: .now() + seconds + 4)

        if denied {
            return "蓝牙权限未开启。去 设置 → 隐私与安全性 → 蓝牙 打开后再试。"
        }
        manager?.stopScan()
        guard !found.isEmpty else { return "这段时间没扫到周边蓝牙设备" }

        let lines = found.sorted { $0.value > $1.value }.prefix(20).map { name, rssi in
            "\(name)（信号 \(rssi) dBm）"
        }
        return "扫到 \(found.count) 个蓝牙设备：\n" + lines.joined(separator: "\n")
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
            DispatchQueue.global().asyncAfter(deadline: .now() + 5.5) { [weak self] in
                self?.semaphore.signal()
            }
        case .unauthorized:
            denied = true
            semaphore.signal()
        default:
            semaphore.signal()
        }
    }

    func centralManager(_ central: CBCentralManager,
                        didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any],
                        rssi RSSI: NSNumber) {
        let name = peripheral.name
            ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
            ?? "未命名设备"
        found[name] = RSSI.intValue
    }
}
