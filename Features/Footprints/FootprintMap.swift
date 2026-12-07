import MapKit
import SwiftUI

extension Footprint {
    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

extension FootprintColor {
    var uiColor: UIColor { uiColor(brightnessMultiplier: 1) }

    func uiColor(brightnessMultiplier: CGFloat) -> UIColor {
        let brightest = CGFloat(max(red, green, blue))
        // Cap the shared gain at the first channel's limit to preserve the RGB ratios.
        let gain = min(brightnessMultiplier, 255 / max(1, brightest)) / 255
        return UIColor(red: CGFloat(red) * gain, green: CGFloat(green) * gain,
                       blue: CGFloat(blue) * gain, alpha: 1)
    }
}

@MainActor
final class FootprintViewport {
    static let neighborhoodMeters: CLLocationDistance = 1_500
    weak var map: MKMapView?
    private var searchPin: MKPointAnnotation?

    var searchRegion: MKCoordinateRegion? {
        guard let region = map?.region, region.span.latitudeDelta < 15 else { return nil }
        return region
    }

    func showSearchResult(_ item: MKMapItem, isPicking: Bool, animated: Bool) {
        guard let map else { return }
        let coordinate = item.placemark.coordinate
        clearSearchPin()
        if !isPicking {
            let pin = MKPointAnnotation()
            pin.coordinate = coordinate
            pin.title = item.name
            searchPin = pin
            map.addAnnotation(pin)
        }
        map.setRegion(Self.neighborhood(around: coordinate), animated: animated && !isPicking)
    }

    func clearSearchPin() {
        if let searchPin { map?.removeAnnotation(searchPin) }
        searchPin = nil
    }

    var crosshairCoordinate: CLLocationCoordinate2D? {
        guard let map, !map.bounds.isEmpty else { return nil }
        let center = CGPoint(x: map.bounds.midX, y: map.bounds.midY)
        let coordinate = map.convert(center, toCoordinateFrom: map)
        return CLLocationCoordinate2DIsValid(coordinate) ? coordinate : nil
    }

    func center(on coordinate: CLLocationCoordinate2D) {
        guard let map else { return }
        if map.region.span.latitudeDelta > 0.035 {
            map.setRegion(Self.neighborhood(around: coordinate), animated: false)
        } else {
            map.setCenter(coordinate, animated: false)
        }
    }

    static func neighborhood(around coordinate: CLLocationCoordinate2D) -> MKCoordinateRegion {
        MKCoordinateRegion(center: coordinate, latitudinalMeters: neighborhoodMeters,
                           longitudinalMeters: neighborhoodMeters)
    }
}

final class FootprintTouchView: UIView {
    var containsMarker: ((CGPoint) -> Bool)?

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        super.point(inside: point, with: event) && containsMarker?(point) == true
    }
}

final class FootprintMapCanvas: UIView {
    let map = MKMapView()
    let markerTouches = FootprintTouchView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(map)
        addSubview(markerTouches)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        map.frame = bounds
        markerTouches.frame = bounds
    }
}

struct FootprintMap: UIViewRepresentable {
    let points: [Footprint]
    let viewport: FootprintViewport
    let isPicking: Bool
    let focusedID: UUID?
    let selectedID: UUID?
    let reduceMotion: Bool
    let canMove: Bool
    let move: (UUID, CLLocationCoordinate2D) async -> Bool
    var isPreview = false
    let select: (UUID) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> FootprintMapCanvas {
        let canvas = FootprintMapCanvas(frame: .zero)
        let map = canvas.map
        let style = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .default)
        style.pointOfInterestFilter = .includingAll
        map.preferredConfiguration = style
        map.overrideUserInterfaceStyle = .dark
        map.isPitchEnabled = false
        map.isRotateEnabled = false
        map.register(FootprintMarker.self, forAnnotationViewWithReuseIdentifier: FootprintMarker.reuseID)
        setInitialRegion(on: map)
        map.delegate = context.coordinator
        if isPreview {
            canvas.isUserInteractionEnabled = false
            map.showsCompass = false
        } else {
            context.coordinator.installMarkerGestures(on: canvas)
        }
        viewport.map = map
        return canvas
    }

    private func setInitialRegion(on map: MKMapView) {
        if let latest = points.max(by: { $0.savedAt < $1.savedAt }) {
            map.setRegion(FootprintViewport.neighborhood(around: latest.coordinate), animated: false)
        } else {
            map.setVisibleMapRect(.world, animated: false)
        }
    }

    func updateUIView(_ canvas: FootprintMapCanvas, context: Context) {
        let map = canvas.map
        let coordinator = context.coordinator
        coordinator.select = select
        coordinator.move = move
        coordinator.allowsMoving = canMove && !isPicking
        coordinator.allowsSelection = !isPicking
        coordinator.setMarkerBreathing(!isPreview && !isPicking && !reduceMotion, on: map)
        if coordinator.points != points {
            if isPreview { setInitialRegion(on: map) }
            coordinator.updatePoints(points, on: map)
        }
        guard !isPreview else { return }
        coordinator.setSelectedMarker(selectedID, on: map)
        if focusedID != coordinator.focusedID {
            coordinator.focusedID = focusedID
            coordinator.highlightID = reduceMotion ? nil : focusedID
            if let id = focusedID, let annotation = coordinator.annotations[id] {
                let center = MKMapPoint(annotation.coordinate)
                if map.region.span.latitudeDelta > 0.35 {
                    map.setRegion(FootprintViewport.neighborhood(around: annotation.coordinate), animated: !reduceMotion)
                } else if !map.visibleMapRect.contains(center) {
                    map.setCenter(annotation.coordinate, animated: !reduceMotion)
                }
            }
        }
        if let id = coordinator.highlightID, let annotation = coordinator.annotations[id],
           let marker = map.view(for: annotation) as? FootprintMarker {
            coordinator.highlightID = nil
            marker.flash()
        }
    }

    @MainActor
    final class Coordinator: NSObject, @preconcurrency MKMapViewDelegate, UIGestureRecognizerDelegate {
        var select: ((UUID) -> Void)?
        var move: ((UUID, CLLocationCoordinate2D) async -> Bool)?
        var allowsMoving = false
        var allowsSelection = true
        var points: [Footprint] = []
        var annotations: [UUID: FootprintAnnotation] = [:]
        var focusedID: UUID?
        var highlightID: UUID?
        private var diameter = Footprint.markerDiameter(metersPerPoint: 0)
        private var markersBreathe = false
        private var drag: Drag?
        private var savingMove = false
        private var selectedMarkerID: UUID?
        private weak var map: MKMapView?
        private weak var heldMarker: FootprintMarker?
        private var holdStart = CGPoint.zero
        private lazy var markerTap = UITapGestureRecognizer(target: self, action: #selector(didTapMarker(_:)))
        private lazy var markerHold = UILongPressGestureRecognizer(target: self, action: #selector(didHoldMarker(_:)))
        private lazy var markerPan = UIPanGestureRecognizer(target: self, action: #selector(didPanFromMarker(_:)))

        private struct Drag {
            let point: FootprintAnnotation
            let original: CLLocationCoordinate2D
            let touchStart: CGPoint
            let markerStart: CGPoint
            var destination: CLLocationCoordinate2D?
        }

        private var canSelectMarker: Bool { allowsSelection && drag == nil && !savingMove }
        private var canBeginMove: Bool { allowsMoving && drag == nil && !savingMove }

        func installMarkerGestures(on canvas: FootprintMapCanvas) {
            map = canvas.map
            let touches = canvas.markerTouches
            touches.containsMarker = { [weak self] position in
                guard let self, let map, canSelectMarker else { return false }
                return marker(at: position, on: map) != nil
            }
            markerTap.delegate = self
            markerHold.delegate = self
            markerHold.minimumPressDuration = 0.45
            markerHold.numberOfTouchesRequired = 1
            markerPan.maximumNumberOfTouches = 1
            markerTap.require(toFail: markerHold)
            markerPan.require(toFail: markerHold)
            touches.addGestureRecognizer(markerTap)
            touches.addGestureRecognizer(markerHold)
            touches.addGestureRecognizer(markerPan)
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let map else { return false }
            let position = touch.location(in: map)
            let target = marker(at: position, on: map)
            if gesture === markerHold {
                heldMarker = canBeginMove ? target : nil
                holdStart = position
                return heldMarker != nil
            }
            return canSelectMarker && target != nil
        }

        private func marker(at touch: CGPoint, on map: MKMapView) -> FootprintMarker? {
            var nearest: FootprintMarker?
            var distance: CGFloat = 22
            for case let point as FootprintAnnotation in map.annotations(in: map.visibleMapRect) {
                let center = map.convert(point.coordinate, toPointTo: map)
                let candidateDistance = hypot(center.x - touch.x, center.y - touch.y)
                if candidateDistance < distance, let marker = map.view(for: point) as? FootprintMarker {
                    nearest = marker
                    distance = candidateDistance
                }
            }
            return nearest
        }

        func setSelectedMarker(_ id: UUID?, on map: MKMapView) {
            guard selectedMarkerID != id else { return }
            if let previous = selectedMarkerID, let annotation = annotations[previous] {
                (map.view(for: annotation) as? FootprintMarker)?.setDetailSelected(false)
            }
            selectedMarkerID = id
            if let id, let annotation = annotations[id] {
                (map.view(for: annotation) as? FootprintMarker)?.setDetailSelected(true)
            }
        }

        func setMarkerBreathing(_ enabled: Bool, on map: MKMapView) {
            guard enabled != markersBreathe else { return }
            markersBreathe = enabled
            for annotation in annotations.values {
                (map.view(for: annotation) as? FootprintMarker)?.setBreathing(enabled)
            }
        }

        func updatePoints(_ points: [Footprint], on map: MKMapView) {
            self.points = points
            let present = Set(points.map(\.id))
            for id in annotations.keys.filter({ !present.contains($0) }) {
                if let annotation = annotations.removeValue(forKey: id) { map.removeAnnotation(annotation) }
            }
            var insertions: [FootprintAnnotation] = []
            for point in points {
                if let annotation = annotations[point.id], annotation.coordinate.latitude == point.latitude,
                   annotation.coordinate.longitude == point.longitude, annotation.savedAt == point.savedAt {
                    let color = point.color ?? .mint
                    if annotation.color != color {
                        annotation.color = color
                        (map.view(for: annotation) as? FootprintMarker)?.setColor(color)
                    }
                    continue
                }
                if let previous = annotations[point.id] { map.removeAnnotation(previous) }
                let annotation = FootprintAnnotation(point: point)
                annotations[point.id] = annotation
                insertions.append(annotation)
            }
            updateDiameter(of: map)
            map.addAnnotations(insertions)
        }

        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
            updateDiameter(of: mapView)
        }

        private func updateDiameter(of map: MKMapView) {
            guard map.bounds.width > 0 else { return }
            let scale = map.visibleMapRect.size.width / Double(map.bounds.width)
            let metersPerPoint = scale * MKMetersPerMapPointAtLatitude(map.centerCoordinate.latitude)
            let next = Footprint.markerDiameter(metersPerPoint: metersPerPoint)
            guard abs(next - diameter) > 0.05 else { return }
            diameter = next
            for case let item as FootprintAnnotation in map.annotations(in: map.visibleMapRect) {
                (map.view(for: item) as? FootprintMarker)?.setDiameter(next)
            }
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let point = annotation as? FootprintAnnotation else { return nil }
            let marker = mapView.dequeueReusableAnnotationView(withIdentifier: FootprintMarker.reuseID, for: point)
            guard let marker = marker as? FootprintMarker else { return nil }
            marker.setDiameter(diameter)
            marker.setColor(point.color)
            marker.setBreathing(markersBreathe)
            marker.setDetailSelected(point.id == selectedMarkerID)
            marker.onActivate = { [weak self, weak marker] in
                guard let marker else { return false }
                return self?.activate(marker) == true
            }
            marker.accessibilityLabel = "足迹，" + point.savedAt.formatted(date: .abbreviated, time: .shortened)
            marker.accessibilityIdentifier = "footprint-marker"
            return marker
        }

        @objc private func didPanFromMarker(_ gesture: UIPanGestureRecognizer) {
            guard let map, drag == nil,
                  gesture.state == .began || gesture.state == .changed || gesture.state == .ended else { return }
            let translation = gesture.translation(in: map)
            let center = CGPoint(x: map.bounds.midX - translation.x, y: map.bounds.midY - translation.y)
            let coordinate = map.convert(center, toCoordinateFrom: map)
            if CLLocationCoordinate2DIsValid(coordinate) { map.setCenter(coordinate, animated: false) }
            gesture.setTranslation(.zero, in: map)
        }

        @objc private func didTapMarker(_ gesture: UITapGestureRecognizer) {
            guard let map, let marker = marker(at: gesture.location(in: map), on: map) else { return }
            _ = activate(marker)
        }

        private func activate(_ marker: FootprintMarker) -> Bool {
            guard canSelectMarker, let point = marker.annotation as? FootprintAnnotation, let select else { return false }
            if markersBreathe { marker.flash() }
            select(point.id)
            return true
        }

        @objc private func didHoldMarker(_ gesture: UILongPressGestureRecognizer) {
            guard let map else { return }
            let touch = gesture.location(in: map)
            switch gesture.state {
            case .began:
                guard canBeginMove, let marker = heldMarker,
                      let point = marker.annotation as? FootprintAnnotation else { return }
                drag = Drag(point: point, original: point.coordinate, touchStart: holdStart,
                            markerStart: map.convert(point.coordinate, toPointTo: map))
                marker.setDragHighlight(true)
                UISelectionFeedbackGenerator().selectionChanged()
            case .changed:
                guard var drag else { return }
                drag.destination = movedCoordinate(for: drag, at: touch, on: map)
                drag.point.coordinate = drag.destination ?? drag.original
                self.drag = drag
            case .ended, .cancelled, .failed:
                heldMarker = nil
                guard let drag else { return }
                self.drag = nil
                (map.view(for: drag.point) as? FootprintMarker)?.setDragHighlight(false)

                guard gesture.state == .ended, let destination = drag.destination else {
                    drag.point.coordinate = drag.original
                    return
                }
                drag.point.coordinate = destination
                savingMove = true
                Task {
                    let saved = await move?(drag.point.id, destination) ?? false
                    if !saved { drag.point.coordinate = drag.original }
                    savingMove = false
                }
            default:
                break
            }
        }

        private func movedCoordinate(for drag: Drag, at touch: CGPoint, on map: MKMapView)
            -> CLLocationCoordinate2D? {
            let offset = CGPoint(x: touch.x - drag.touchStart.x, y: touch.y - drag.touchStart.y)
            guard hypot(offset.x, offset.y) > 2 else { return nil }
            let bounds = map.bounds.insetBy(dx: 10, dy: 10)
            guard !bounds.isEmpty else { return nil }
            let center = CGPoint(
                x: min(max(bounds.minX, drag.markerStart.x + offset.x), bounds.maxX),
                y: min(max(bounds.minY, drag.markerStart.y + offset.y), bounds.maxY)
            )
            let coordinate = map.convert(center, toCoordinateFrom: map)
            return CLLocationCoordinate2DIsValid(coordinate) ? coordinate : nil
        }

        func mapView(_ mapView: MKMapView, didAdd views: [MKAnnotationView]) {
            for case let marker as FootprintMarker in views {
                marker.setDiameter(diameter)
                if let point = marker.annotation as? FootprintAnnotation, point.id == highlightID {
                    highlightID = nil
                    marker.flash()
                }
            }
        }
    }
}

final class FootprintAnnotation: NSObject, MKAnnotation {
    let id: UUID
    let savedAt: Date
    var color: FootprintColor
    @objc dynamic var coordinate: CLLocationCoordinate2D

    init(point: Footprint) {
        id = point.id
        savedAt = point.savedAt
        color = point.color ?? .mint
        coordinate = point.coordinate
        super.init()
    }
}

private final class FootprintMarker: MKAnnotationView {
    static let reuseID = "FootprintMarker"
    private static let breathingKey = "footprint-breathing"
    private static let breathingPeriod: CFTimeInterval = 1.2
    private let dot = UIView()
    private let ring = UIView()
    private var diameter = CGFloat(Footprint.markerDiameter(metersPerPoint: 0))
    private var breathes = false
    private var dragHighlight = false
    private var detailSelected = false
    var onActivate: (() -> Bool)?

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        bounds = CGRect(x: 0, y: 0, width: 44, height: 44)
        canShowCallout = false
        clusteringIdentifier = nil
        displayPriority = .required
        collisionMode = .circle
        isAccessibilityElement = true
        accessibilityTraits = .button
        dot.layer.borderWidth = 0.75
        dot.layer.shadowOffset = .zero
        dot.layer.shadowRadius = 4
        dot.isUserInteractionEnabled = false
        ring.layer.borderWidth = 1.25
        ring.isUserInteractionEnabled = false
        ring.isHidden = true
        addSubview(ring)
        addSubview(dot)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        setBreathing(false)
        dot.layer.removeAnimation(forKey: "footprint-pulse")
        setDragHighlight(false)
        setDetailSelected(false)
        onActivate = nil
    }

    override func accessibilityActivate() -> Bool {
        onActivate?() == true
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateBreathing()
    }

    func setBreathing(_ enabled: Bool) {
        guard breathes != enabled else { return }
        breathes = enabled
        updateBreathing()
    }

    private func updateBreathing() {
        dot.layer.removeAnimation(forKey: Self.breathingKey)
        guard breathes, window != nil, let point = annotation as? FootprintAnnotation,
              let tint = dot.backgroundColor else { return }

        let color = point.color
        let peak = color.uiColor(brightnessMultiplier: 1.4).cgColor
        let hasDarkFill = max(color.red, color.green, color.blue) < 32
        dot.layer.shadowColor = hasDarkFill ? dot.layer.borderColor : peak

        let brightening = CABasicAnimation(keyPath: "backgroundColor")
        brightening.fromValue = tint.cgColor
        brightening.toValue = peak
        brightening.duration = Self.breathingPeriod / 2

        let glow = CABasicAnimation(keyPath: "shadowOpacity")
        glow.fromValue = 0
        glow.toValue = 0.78
        glow.duration = brightening.duration

        let animation = CAAnimationGroup()
        animation.animations = [brightening, glow]
        animation.duration = brightening.duration
        animation.autoreverses = true
        animation.repeatCount = .infinity
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)

        let now = CACurrentMediaTime()
        let offset = Double(point.id.uuid.0) / 256 * Self.breathingPeriod
        // Keep each footprint's phase when MapKit reuses its annotation view.
        let elapsed = (now + offset).truncatingRemainder(dividingBy: Self.breathingPeriod)
        animation.beginTime = dot.layer.convertTime(now, from: nil) - elapsed
        dot.layer.add(animation, forKey: Self.breathingKey)
    }

    func setColor(_ color: FootprintColor) {
        let tint = color.uiColor
        dot.backgroundColor = tint
        ring.layer.borderColor = tint.cgColor
        let brightness = (0.2126 * Double(color.red) + 0.7152 * Double(color.green) + 0.0722 * Double(color.blue)) / 255
        dot.layer.borderColor = (brightness < 0.35 ? UIColor.white : UIColor.black).withAlphaComponent(0.55).cgColor
        updateBreathing()
    }

    func setDiameter(_ value: Double) {
        diameter = CGFloat(value)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        dot.bounds.size = CGSize(width: diameter, height: diameter)
        dot.center = center
        dot.layer.cornerRadius = diameter / 2
        dot.layer.shadowPath = CGPath(ellipseIn: dot.bounds, transform: nil)
        let outer = diameter + 7
        ring.frame = CGRect(x: center.x - outer / 2, y: center.y - outer / 2, width: outer, height: outer)
        ring.layer.cornerRadius = outer / 2
    }

    func setDetailSelected(_ selected: Bool) {
        detailSelected = selected
        ring.isHidden = !detailSelected && !dragHighlight
    }

    func setDragHighlight(_ highlighted: Bool) {
        dragHighlight = highlighted
        ring.isHidden = !detailSelected && !dragHighlight
    }

    func flash() {
        let pulse = CAKeyframeAnimation(keyPath: "transform.scale")
        pulse.values = [1, 1.65, 1]
        pulse.keyTimes = [0, 0.36, 1]
        pulse.duration = 0.44
        pulse.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        dot.layer.add(pulse, forKey: "footprint-pulse")
    }
}
