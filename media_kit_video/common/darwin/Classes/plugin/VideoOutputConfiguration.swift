import Foundation

public class VideoOutputConfiguration {
  public let width: Int64?
  public let height: Int64?
  public let enableHardwareAcceleration: Bool
  // When set, frames reach Flutter at most once per interval, on a tick
  // shared by every output that sets it.
  public let frameInterval: TimeInterval?

  init(
    width: Int64?,
    height: Int64?,
    enableHardwareAcceleration: Bool,
    frameInterval: TimeInterval?
  ) {
    self.width = width
    self.height = height
    self.enableHardwareAcceleration = enableHardwareAcceleration
    self.frameInterval = frameInterval
  }

  public static func fromDict(_ dict: [String: Any])
    -> VideoOutputConfiguration
  {
    let widthStr = dict["width"] as! String
    let heightStr = dict["height"] as! String
    let enableHardwareAcceleration =
      dict["enableHardwareAcceleration"] as! Bool

    let frameIntervalMs = Int64((dict["frameIntervalMs"] as? String) ?? "")
    let frameInterval: TimeInterval? =
      frameIntervalMs.flatMap { $0 > 0 ? Double($0) / 1000 : nil }
    let width: Int64? = Int64(widthStr)
    let height: Int64? = Int64(heightStr)

    return VideoOutputConfiguration(
      width: width,
      height: height,
      enableHardwareAcceleration: enableHardwareAcceleration,
      frameInterval: frameInterval
    )
  }
}
