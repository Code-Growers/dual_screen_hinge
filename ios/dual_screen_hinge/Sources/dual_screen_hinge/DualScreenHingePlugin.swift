import Flutter
import UIKit

private let methodChannelName = "tech.codegrower.iphone_duo_hinge/methods"
private let eventChannelName = "tech.codegrower.iphone_duo_hinge/events"

public final class DualScreenHingePlugin: NSObject, FlutterPlugin {
  private let streamHandler: DualScreenStreamHandler

  init(
    viewControllerProvider: @escaping () -> UIViewController?,
    provider: HingeProviding = HingeProviderFactory.make(),
    regionProvider: ReservedRegionProviding = ReservedRegionProviderFactory.make()
  ) {
    streamHandler = DualScreenStreamHandler(
      viewControllerProvider: viewControllerProvider,
      provider: provider,
      regionProvider: regionProvider
    )
    super.init()
  }

  convenience init(viewController: UIViewController?) {
    self.init(viewControllerProvider: { [weak viewController] in viewController })
  }

  public static func register(with registrar: FlutterPluginRegistrar) {
    // With the UIScene lifecycle the engine registers plugins before its view
    // controller exists, so resolve the view controller when it is needed.
    // The registrar only references its engine weakly, so this is not a cycle.
    let plugin = DualScreenHingePlugin(viewControllerProvider: { registrar.viewController })
    let methods = FlutterMethodChannel(name: methodChannelName, binaryMessenger: registrar.messenger())
    let events = FlutterEventChannel(name: eventChannelName, binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(plugin, channel: methods)
    events.setStreamHandler(plugin.streamHandler)
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    dispatchPrecondition(condition: .onQueue(.main))
    switch call.method {
    case "currentState":
      result(streamHandler.currentState)
    case "capabilities":
      result(streamHandler.capabilities)
    case "startRearDisplay", "stopRearDisplay", "startDualScreen", "stopDualScreen":
      result(FlutterError(
        code: "unsupported",
        message: "iOS does not expose an app-controlled display-mode session API.",
        details: nil
      ))
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}

struct HingeSample: Equatable {
  let angle: Double?
  let status: String
  let hasHinge: Bool
}

struct ReservedRegionSample: Equatable {
  let bounds: CGRect
  let kind: String
  let isActive: Bool
}

protocol ReservedRegionProviding: AnyObject {
  var isSupported: Bool { get }
  func regions(in view: UIView) -> [ReservedRegionSample]
}

final class UnsupportedReservedRegionProvider: ReservedRegionProviding {
  var isSupported: Bool { false }
  func regions(in view: UIView) -> [ReservedRegionSample] { [] }
}

protocol HingeProviding: AnyObject {
  var isSupported: Bool { get }
  func start(on view: UIView, onChange: @escaping (HingeSample) -> Void)
  func stop()
}

final class UnsupportedHingeProvider: HingeProviding {
  var isSupported: Bool { false }
  func start(on view: UIView, onChange: @escaping (HingeSample) -> Void) {
    onChange(HingeSample(angle: nil, status: "unknown", hasHinge: false))
  }
  func stop() {}
}

#if DEBUG
final class MockHingeProvider: HingeProviding {
  var isSupported = true
  private var callback: ((HingeSample) -> Void)?

  func start(on view: UIView, onChange: @escaping (HingeSample) -> Void) {
    callback = onChange
  }

  func send(angle: Double?, status: String, hasHinge: Bool = true) {
    callback?(HingeSample(angle: angle, status: status, hasHinge: hasHinge))
  }

  func stop() { callback = nil }
}
#endif

#if DEBUG
final class MockReservedRegionProvider: ReservedRegionProviding {
  var isSupported = true
  var samples: [ReservedRegionSample] = []

  func regions(in view: UIView) -> [ReservedRegionSample] { samples }
}
#endif

// Hinge symbols are iOS 27.1 API; the define keeps older SDKs from parsing them.
#if DUAL_SCREEN_HINGE_IOS27
@available(iOS 27.1, *)
final class IOS27HingeProvider: HingeProviding {
  private weak var hostView: UIView?
  private var interaction: UIHingeInteraction?
  private(set) var isSupported = false

  func start(on view: UIView, onChange: @escaping (HingeSample) -> Void) {
    stop()
    hostView = view
    let interaction = UIHingeInteraction { [weak self] _, context in
      guard let self else { return }
      guard let hinge = context.hinge else {
        DispatchQueue.main.async {
          self.isSupported = false
          onChange(HingeSample(angle: nil, status: "unknown", hasHinge: false))
        }
        return
      }
      let status = Self.statusName(hinge.status)
      let degrees = hingeDegrees(fromRadians: Double(hinge.angle))
      DispatchQueue.main.async {
        self.isSupported = true
        onChange(HingeSample(
          angle: degrees,
          status: status,
          hasHinge: true
        ))
      }
    }
    self.interaction = interaction
    view.addInteraction(interaction)
  }

  func stop() {
    if let interaction { hostView?.removeInteraction(interaction) }
    interaction = nil
    hostView = nil
    isSupported = false
  }

  static func statusName(_ status: UIHinge.Status) -> String {
    switch status {
    case .closed: return "closed"
    case .partiallyOpen: return "partiallyOpen"
    case .fullyOpen: return "fullyOpen"
    default: return "unknown"
    }
  }
}
#endif

// Reserved-region symbols first appear in the iOS 27.1 SDK. Keeping them in a
// separate compilation block lets older Xcode versions build the safe fallback.
#if DUAL_SCREEN_HINGE_IOS271
@available(iOS 27.1, *)
final class IOS271ReservedRegionProvider: ReservedRegionProviding {
  var isSupported: Bool { true }

  func regions(in view: UIView) -> [ReservedRegionSample] {
    samples(in: view, kind: .division, name: "division")
      + samples(in: view, kind: .occlusion, name: "occlusion")
  }

  private func samples(
    in view: UIView,
    kind: UIView.ReservedRegion.Kind,
    name: String
  ) -> [ReservedRegionSample] {
    view.reservedRegions(kind: kind, options: .includeInactive).map { region in
      ReservedRegionSample(bounds: region.frame, kind: name, isActive: region.isActive)
    }
  }
}
#endif

enum VerticalBarEdgeReader {
  static func edge(of view: UIView?) -> String {
    // A view outside a window has default traits, not the system's placement.
    guard let view, view.window != nil else { return "unknown" }
    #if DUAL_SCREEN_HINGE_VERTICAL_BAR
    if #available(iOS 27.1, *) {
      let traits = view.traitCollection
      switch traits.verticalBarEdge {
      case .unspecified: return "none"
      case .leading: return physicalBarEdge(leading: true, layoutDirection: traits.layoutDirection)
      case .trailing: return physicalBarEdge(leading: false, layoutDirection: traits.layoutDirection)
      @unknown default: return "unknown"
      }
    }
    #endif
    return "unknown"
  }

  // UIKit documents these traits as the way to observe bar-edge changes.
  // Observers are attached from onListen, which runs on the main thread.
  static func observeChanges(on view: UIView, onChange: @escaping () -> Void) {
    #if DUAL_SCREEN_HINGE_VERTICAL_BAR
    if #available(iOS 27.1, *) {
      MainActor.assumeIsolated {
        _ = view.registerForTraitChanges(
          UITraitCollection.systemTraitsAffectingVerticalBarEdge
        ) { (_: UIView, _: UITraitCollection) in onChange() }
      }
    }
    #endif
  }
}

enum HingeProviderFactory {
  static func make() -> HingeProviding {
    #if DUAL_SCREEN_HINGE_IOS27
    if #available(iOS 27.1, *) { return IOS27HingeProvider() }
    #endif
    return UnsupportedHingeProvider()
  }
}

enum ReservedRegionProviderFactory {
  static func make() -> ReservedRegionProviding {
    #if DUAL_SCREEN_HINGE_IOS271
    if #available(iOS 27.1, *) { return IOS271ReservedRegionProvider() }
    #endif
    return UnsupportedReservedRegionProvider()
  }
}

private final class TraitObserverView: UIView {
  var onGeometryChange: (() -> Void)?
  /// Queries the reserved regions during layout. UIKit then tracks them and
  /// lays this view out again when they change, even without a hinge update.
  var trackReservedRegions: (() -> Void)?

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    guard previousTraitCollection != traitCollection else { return }
    onGeometryChange?()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    trackReservedRegions?()
    onGeometryChange?()
  }

  override func safeAreaInsetsDidChange() {
    super.safeAreaInsetsDidChange()
    onGeometryChange?()
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    onGeometryChange?()
  }
}

final class DualScreenStreamHandler: NSObject, FlutterStreamHandler {
  private let viewControllerProvider: () -> UIViewController?
  private let provider: HingeProviding
  private let regionProvider: ReservedRegionProviding
  private var observerView: TraitObserverView?
  private var sink: FlutterEventSink?
  private var pendingSample: HingeSample?
  private var geometryDirty = false
  private var displayLink: CADisplayLink?
  private var lastEvent: NSDictionary?
  private var sample = HingeSample(angle: nil, status: "unknown", hasHinge: false)
  private var windowObserver: NSObjectProtocol?

  init(
    viewControllerProvider: @escaping () -> UIViewController?,
    provider: HingeProviding,
    regionProvider: ReservedRegionProviding = UnsupportedReservedRegionProvider()
  ) {
    self.viewControllerProvider = viewControllerProvider
    self.provider = provider
    self.regionProvider = regionProvider
  }

  convenience init(
    viewController: UIViewController?,
    provider: HingeProviding,
    regionProvider: ReservedRegionProviding = UnsupportedReservedRegionProvider()
  ) {
    self.init(
      viewControllerProvider: { [weak viewController] in viewController },
      provider: provider,
      regionProvider: regionProvider
    )
  }

  private var hostView: UIView? { viewControllerProvider()?.viewIfLoaded }

  var capabilities: [String: Any] {
    let hingeSupported = sample.hasHinge || provider.isSupported
    let geometrySupported = regionProvider.isSupported
    return [
      "platformSupported": hingeSupported || geometrySupported,
      "hingeAngleSensor": hingeSupported,
      "layoutFeatures": hingeSupported || geometrySupported,
      "reservedRegionGeometry": geometrySupported,
      "rearDisplay": false,
      "dualScreenPresentation": false,
    ]
  }

  var currentState: [String: Any] { buildState() }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    dispatchPrecondition(condition: .onQueue(.main))
    tearDown()
    sink = events

    let link = CADisplayLink(target: self, selector: #selector(displayFrame))
    link.isPaused = true
    link.add(to: .main, forMode: .common)
    displayLink = link

    if !attachObserverIfPossible() {
      // The Flutter view controller may not be in a window yet. Retry when a
      // window becomes visible rather than polling.
      windowObserver = NotificationCenter.default.addObserver(
        forName: UIWindow.didBecomeVisibleNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in
        guard let self, self.attachObserverIfPossible() else { return }
        self.removeWindowObserver()
        self.scheduleGeometryUpdate()
      }
    }
    emit(force: true)
    return nil
  }

  @discardableResult
  private func attachObserverIfPossible() -> Bool {
    guard observerView == nil else { return true }
    guard let hostView else { return false }

    let observer = TraitObserverView(frame: hostView.bounds)
    observer.backgroundColor = .clear
    observer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    observer.isUserInteractionEnabled = false
    observer.accessibilityElementsHidden = true
    observerView = observer
    hostView.addSubview(observer)
    observer.trackReservedRegions = { [weak self] in _ = self?.reservedRegions() }
    observer.onGeometryChange = { [weak self] in self?.scheduleGeometryUpdate() }
    VerticalBarEdgeReader.observeChanges(on: observer) { [weak observer] in
      observer?.onGeometryChange?()
    }

    provider.start(on: observer) { [weak self] next in
      guard let self else { return }
      if Thread.isMainThread {
        self.pendingSample = next
        self.displayLink?.isPaused = false
      } else {
        DispatchQueue.main.async {
          self.pendingSample = next
          self.displayLink?.isPaused = false
        }
      }
    }
    return true
  }

  private func removeWindowObserver() {
    if let windowObserver { NotificationCenter.default.removeObserver(windowObserver) }
    windowObserver = nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    dispatchPrecondition(condition: .onQueue(.main))
    tearDown()
    return nil
  }

  @objc private func displayFrame() {
    let next = pendingSample
    let shouldUpdateGeometry = geometryDirty
    pendingSample = nil
    geometryDirty = false
    if let next { sample = next }
    guard next != nil || shouldUpdateGeometry else {
      displayLink?.isPaused = true
      return
    }
    emit(force: false)
    displayLink?.isPaused = true
  }

  private func scheduleGeometryUpdate() {
    guard Thread.isMainThread else {
      DispatchQueue.main.async { [weak self] in self?.scheduleGeometryUpdate() }
      return
    }
    geometryDirty = true
    if let displayLink {
      displayLink.isPaused = false
    } else {
      emit(force: false)
    }
  }

  private func tearDown() {
    removeWindowObserver()
    provider.stop()
    observerView?.trackReservedRegions = nil
    observerView?.onGeometryChange = nil
    observerView?.removeFromSuperview()
    observerView = nil
    displayLink?.invalidate()
    displayLink = nil
    pendingSample = nil
    geometryDirty = false
    sink = nil
    lastEvent = nil
  }

  private func emit(force: Bool) {
    guard Thread.isMainThread else {
      DispatchQueue.main.async { [weak self] in self?.emit(force: force) }
      return
    }
    guard let sink else { return }
    let event = buildState() as NSDictionary
    guard force || lastEvent == nil || !event.isEqual(lastEvent) else { return }
    lastEvent = event
    sink(event)
  }

  private func buildState() -> [String: Any] {
    // Only a delivered sample proves platform posture data; the provider can
    // report support a frame before its sample reaches the display link.
    let hasHinge = sample.hasHinge
    let regions = reservedRegions()
    let role = screenRole(hasHinge: hasHinge, regions: regions)
    let mappedPosture = mapNativeHingePosture(sample.status)
    let layoutView = observerView ?? hostView
    return [
      "schemaVersion": 1,
      "activeScreen": role.name,
      "isInnerScreen": role.isInner ?? NSNull(),
      "windowPlacement": windowPlacementName(of: layoutView?.window),
      "verticalBarEdge": VerticalBarEdgeReader.edge(of: layoutView),
      "hingeAngle": sample.angle ?? NSNull(),
      "posture": mappedPosture,
      "postureSource": hasHinge ? "platform" : "unavailable",
      "displayFeatures": displayFeatures(from: regions),
      "reservedRegions": regions.map(regionDictionary),
      "supportedPostures": hasHinge ? ["flat", "halfOpened", "closed"] : [],
      "displayModes": [
        "rearDisplay": mode(state: "unsupported"),
        "dualScreen": mode(state: "unsupported"),
      ],
    ]
  }

  private func mode(state: String) -> [String: Any] {
    ["state": state, "isContentVisible": false, "errorCode": NSNull()]
  }

  private func reservedRegions() -> [ReservedRegionSample] {
    guard let hostView, regionProvider.isSupported else { return [] }
    return regionProvider.regions(in: hostView)
  }

  private func screenRole(
    hasHinge: Bool,
    regions: [ReservedRegionSample]
  ) -> (name: String, isInner: Bool?) {
    if regions.contains(where: { $0.kind == "division" }) {
      return ("inner", true)
    }

    guard hasHinge || regionProvider.isSupported else { return ("unknown", nil) }

    let roleView = observerView ?? hostView
    if !regionProvider.isSupported {
      guard let roleView else { return ("unknown", nil) }
      let inner = roleView.traitCollection.horizontalSizeClass == .regular
      return (inner ? "inner" : "outer", inner)
    }

    guard
      let roleView,
      let window = roleView.window,
      let scene = window.windowScene
    else { return ("unknown", nil) }

    let windowSize = window.bounds.size
    let screenSize = scene.screen.coordinateSpace.bounds.size
    let isFullScreen = abs(windowSize.width - screenSize.width) < 0.5
      && abs(windowSize.height - screenSize.height) < 0.5
    guard isFullScreen else { return ("unknown", nil) }

    let traits = roleView.traitCollection
    if traits.horizontalSizeClass == .regular && traits.verticalSizeClass == .regular {
      return ("inner", true)
    }
    if traits.horizontalSizeClass == .compact {
      return ("outer", false)
    }
    return ("unknown", nil)
  }

  private func windowPlacementName(of window: UIWindow?) -> String {
    guard let window, let scene = window.windowScene else { return "unknown" }
    let screenSpace = scene.screen.coordinateSpace
    return windowPlacement(
      windowFrame: window.convert(window.bounds, to: screenSpace),
      screenBounds: screenSpace.bounds
    )
  }

  private func displayFeatures(
    from regions: [ReservedRegionSample]
  ) -> [[String: Any]] {
    regions.compactMap { region in
      guard region.kind == "division", region.isActive else { return nil }
      let orientation = region.bounds.height >= region.bounds.width ? "vertical" : "horizontal"
      return [
        "bounds": boundsDictionary(region.bounds),
        "type": "fold",
        "orientation": orientation,
        "occlusion": "none",
        "isSeparating": true,
        "nativeState": sample.status,
      ]
    }
  }

  private func regionDictionary(_ region: ReservedRegionSample) -> [String: Any] {
    [
      "bounds": boundsDictionary(region.bounds),
      "kind": region.kind,
      "isActive": region.isActive,
    ]
  }

  private func boundsDictionary(_ bounds: CGRect) -> [String: Double] {
    [
      "left": bounds.minX,
      "top": bounds.minY,
      "right": bounds.maxX,
      "bottom": bounds.maxY,
    ]
  }
}

// UIHinge.angle is reported in radians; the Dart API uses degrees.
func hingeDegrees(fromRadians radians: Double) -> Double {
  radians * 180 / .pi
}

// Split View windows touch exactly one horizontal screen edge. Frames are in
// the screen's interface-oriented space, so left and right match what people see.
func windowPlacement(windowFrame: CGRect, screenBounds: CGRect) -> String {
  guard !windowFrame.isEmpty, !screenBounds.isEmpty else { return "unknown" }
  let touchesLeft = abs(windowFrame.minX - screenBounds.minX) < 0.5
  let touchesRight = abs(windowFrame.maxX - screenBounds.maxX) < 0.5
  switch (touchesLeft, touchesRight) {
  case (true, true): return "full"
  case (true, false): return "left"
  case (false, true): return "right"
  default: return "unknown"
  }
}

// Flutter lays out in physical left/right; UIKit reports the bar edge
// relative to the layout direction.
func physicalBarEdge(
  leading: Bool,
  layoutDirection: UITraitEnvironmentLayoutDirection
) -> String {
  leading == (layoutDirection == .rightToLeft) ? "right" : "left"
}

func mapNativeHingePosture(_ native: String) -> String {
  switch native.lowercased().replacingOccurrences(of: "_", with: "") {
  case "flat", "fullyopen": return "flat"
  case "halfopened", "partiallyopen": return "halfOpened"
  case "closed": return "closed"
  case "tent": return "tent"
  default: return "unknown"
  }
}
