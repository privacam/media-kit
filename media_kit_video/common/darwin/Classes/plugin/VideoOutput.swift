import CoreGraphics
import Foundation

#if canImport(Flutter)
  import Flutter
#elseif canImport(FlutterMacOS)
  import FlutterMacOS
#endif

// This class creates and manipulates the different types of FlutterTexture,
// handles resizing, rendering calls, and notify Flutter when a new frame is
// available to render.
//
// To improve the user experience, a worker is used to execute heavy tasks on a
// dedicated thread.
public class VideoOutput: NSObject {
  // Will be called on the main thread
  public typealias TextureUpdateCallback = (Int64, CGSize) -> Void

  private static let isSimulator: Bool = {
    let isSim: Bool
    #if targetEnvironment(simulator)
      isSim = true
    #else
      isSim = false
    #endif
    return isSim
  }()

  private let handle: OpaquePointer
  private let enableHardwareAcceleration: Bool
  private let registry: FlutterTextureRegistry
  private let textureUpdateCallback: TextureUpdateCallback
  private let worker: Worker = .init()
  private var width: Int64?
  private var height: Int64?
  private var texture: ResizableTextureProtocol!
  private var textureId: Int64 = -1
  private var currentSize: CGSize = CGSize.zero
  private var disposed: Bool = false
  // Frame pacing (`frameInterval`): touched on the worker thread only.
  private let frameInterval: TimeInterval?
  private var hasRendered: Bool = false
  private var pending: Bool = false
  private var joinedTicker: Bool = false

  init(
    handle: Int64,
    configuration: VideoOutputConfiguration,
    registry: FlutterTextureRegistry,
    textureUpdateCallback: @escaping TextureUpdateCallback
  ) {
    let handle = OpaquePointer(bitPattern: Int(handle))
    assert(handle != nil, "handle casting")

    self.handle = handle!
    width = configuration.width
    height = configuration.height
    enableHardwareAcceleration = configuration.enableHardwareAcceleration
    frameInterval = configuration.frameInterval
    self.registry = registry
    self.textureUpdateCallback = textureUpdateCallback

    super.init()

    worker.enqueue {
      self._init()
    }
  }

  deinit {
    worker.cancel()

    disposed = true
    disposeTextureId()
  }

  public func setSize(width: Int64?, height: Int64?) {
    worker.enqueue {
      self.width = width
      self.height = height
    }
  }

  private func _init() {
    let enableHardwareAcceleration =
      VideoOutput.isSimulator ? false : enableHardwareAcceleration

    NSLog(
      "VideoOutput: enableHardwareAcceleration: \(enableHardwareAcceleration)"
    )

    if VideoOutput.isSimulator {
      NSLog(
        "VideoOutput: warning: hardware rendering is disabled in the iOS simulator, due to an incompatibility with OpenGL ES"
      )
    }

    if enableHardwareAcceleration {
      texture = SafeResizableTexture(
        TextureHW(
          handle: handle,
          // Use `weak self` to prevent memory leaks
          updateCallback: { [weak self]() in
            guard let that = self else {
              return
            }
            that.updateCallback()
          }
        )
      )
    } else {
      texture = SafeResizableTexture(
        TextureSW(
          handle: handle,
          // Use `weak self` to prevent memory leaks
          updateCallback: { [weak self]() in
            guard let that = self else {
              return
            }
            that.updateCallback()
          }
        )
      )
    }

    DispatchQueue.main.sync { [weak self]() in
      guard let that = self else {
        return
      }
      that.registerTextureId()
    }
  }

  // Must be run on the main thread
  private func registerTextureId() {
    // Textures must be registered on the platform thread.
    textureId = registry.register(texture)
    // textureUpdateCallback must run on the main thread
    textureUpdateCallback(textureId, CGSize(width: 0, height: 0))
  }

  private func disposeTextureId() {
    let registry_ = self.registry
    let textureId_ = self.textureId
    textureId = -1
    DispatchQueue.main.async {
      // Textures must be unregistered on the platform thread
      registry_.unregisterTexture(textureId_)
    }
  }

  public func updateCallback() {
    worker.enqueue {
      self._updateCallback()
    }
  }

  private func _updateCallback() {
    let size = videoSize

    if size.width == 0 || size.height == 0 {
      return
    }

    var resized = false
    if currentSize != size {
      currentSize = size
      resized = true

      texture.resize(size)
      DispatchQueue.main.sync { [weak self] in
        guard let that = self else { return }
        // textureUpdateCallback must run on the main thread
        that.textureUpdateCallback(that.textureId, size)
      }
    }

    if disposed {
      return
    }

    // Paced: after the first frame and while the size holds, take the frame
    // without drawing it; the shared tick draws the newest one.
    if let interval = frameInterval, hasRendered, !resized {
      texture.skip()
      pending = true
      if !joinedTicker {
        joinedTicker = true
        DispatchQueue.main.async { [weak self] in
          guard let that = self else { return }
          FrameTicker.forInterval(interval).add(that)
        }
      }
      return
    }

    texture.render(size)
    hasRendered = true
    pending = false
    DispatchQueue.main.sync { [weak self] in
      guard let that = self else { return }
      // Textures must be marked as available from the main thread
      that.registry.textureFrameAvailable(that.textureId)
    }
  }

  // Called by the tick: draws the newest skipped frame on the worker thread,
  // then reports whether it drew one. Flutter is told on the main thread, by
  // the tick, for every output at once.
  fileprivate func renderPending(_ done: @escaping (Bool) -> Void) {
    worker.enqueue {
      if self.disposed || !self.pending || self.currentSize == .zero {
        done(false)
        return
      }
      self.pending = false
      self.texture.render(self.currentSize)
      done(true)
    }
  }

  // Must be run on the main thread
  fileprivate func markFrameAvailable() {
    if disposed || textureId < 0 {
      return
    }
    registry.textureFrameAvailable(textureId)
  }

    private var videoSize: CGSize {
        // fixed size
        if width != nil && height != nil {
            return CGSize(
                width: Double(width!),
                height: Double(height!)
            )
        }
        
        let params = MPVHelpers.getVideoOutParams(handle)
        return CGSize(
            width: Double(width ?? (params.rotate == 0 || params.rotate == 180
                                    ? params.dw
                                    : params.dh)),
            height: Double(height ?? (params.rotate == 0 || params.rotate == 180
                                      ? params.dh
                                      : params.dw))
        )
  }
}

// One main-thread timer per interval, shared by every output paced at that
// interval, so their frames reach Flutter together and cost one redraw per tick
// instead of one per output.
final class FrameTicker {
  // Touched on the main thread only.
  private static var tickers: [TimeInterval: FrameTicker] = [:]

  // Must be run on the main thread
  static func forInterval(_ interval: TimeInterval) -> FrameTicker {
    if let ticker = tickers[interval] {
      return ticker
    }
    let ticker = FrameTicker(interval: interval)
    tickers[interval] = ticker
    return ticker
  }

  private let interval: TimeInterval
  private let outputs = NSHashTable<VideoOutput>.weakObjects()
  private var timer: Timer?

  private init(interval: TimeInterval) {
    self.interval = interval
  }

  // Must be run on the main thread
  func add(_ output: VideoOutput) {
    outputs.add(output)
    if timer != nil {
      return
    }
    let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
      self?.tick()
    }
    // `.common`, so the tick keeps running while a list scrolls.
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
  }

  private func tick() {
    let live = outputs.allObjects
    if live.isEmpty {
      timer?.invalidate()
      timer = nil
      return
    }
    let group = DispatchGroup()
    let drawn = Drawn()
    for output in live {
      group.enter()
      output.renderPending { didDraw in
        if didDraw {
          drawn.add(output)
        }
        group.leave()
      }
    }
    // A player disposed mid-tick never answers (its worker is cancelled), so
    // the tick also flushes after one interval; `flush` runs at most once.
    group.notify(queue: .main) {
      drawn.flush()
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + interval) {
      drawn.flush()
    }
  }

  private final class Drawn {
    private let lock = NSLock()
    private var outputs: [VideoOutput] = []

    func add(_ output: VideoOutput) {
      lock.lock()
      outputs.append(output)
      lock.unlock()
    }

    private var flushed = false

    // Must be run on the main thread
    func flush() {
      lock.lock()
      if flushed {
        lock.unlock()
        return
      }
      flushed = true
      let drawn = outputs
      outputs = []
      lock.unlock()
      for output in drawn {
        output.markFrameAvailable()
      }
    }
  }
}
