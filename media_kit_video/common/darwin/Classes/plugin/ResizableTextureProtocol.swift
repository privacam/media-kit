import CoreGraphics

#if canImport(Flutter)
  import Flutter
#elseif canImport(FlutterMacOS)
  import FlutterMacOS
#endif

public protocol ResizableTextureProtocol: NSObject, FlutterTexture {
  func resize(_ size: CGSize)
  func render(_ size: CGSize)
  // Takes libmpv's waiting frame without drawing it
  // (MPV_RENDER_PARAM_SKIP_RENDERING), so its video thread is not held.
  func skip()
}
