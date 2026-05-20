import AVFoundation

public enum CameraDeviceDiscovery {
    public static func availableDevices() -> [AVCaptureDevice] {
        let deviceTypes: [AVCaptureDevice.DeviceType] = [
            .builtInWideAngleCamera,
            .external,
            .continuityCamera,
        ]
        let session = AVCaptureDevice.DiscoverySession(
            deviceTypes: deviceTypes,
            mediaType: .video,
            position: .unspecified
        )
        return session.devices.filter { $0.position != .back }
    }

    public static func defaultDevice() -> AVCaptureDevice? {
        let devices = availableDevices()
        if let external = devices.first(where: { $0.deviceType == .external }) {
            return external
        }
        if let continuity = devices.first(where: { $0.deviceType == .continuityCamera }) {
            return continuity
        }
        if let builtIn = devices.first(where: { $0.deviceType == .builtInWideAngleCamera }) {
            return builtIn
        }
        return devices.first
    }
}
