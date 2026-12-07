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

    init?(pickerColor: Color) {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        guard UIColor(pickerColor).getRed(&red, green: &green, blue: &blue, alpha: &alpha),
              red.isFinite, green.isFinite, blue.isFinite else { return nil }

        func component(_ value: CGFloat) -> UInt8 {
            UInt8((min(1, max(0, value)) * 255).rounded())
        }

        self.init(red: component(red), green: component(green), blue: component(blue))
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

struct FootprintMap: UIViewRepresentable {
    let points: [Footprint]
    let viewport: FootprintViewport
    let isPicking: Bool
    let focusedID: UUID?
    let selectedID: UUID?
    let reduceMotion: Bool
    let select: (UUID) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        let style = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .default)
        style.pointOfInterestFilter = .includingAll
        map.preferredConfiguration = style
        map.overrideUserInterfaceStyle = .dark
        map.isPitchEnabled = false
        map.isRotateEnabled = false
        map.register(FootprintMarker.self, forAnnotationViewWithReuseIdentifier: FootprintMarker.reuseID)
        if let latest = points.max(by: { $0.savedAt < $1.savedAt }) {
            map.setRegion(FootprintViewport.neighborhood(around: latest.coordinate), animated: false)
        } else {
            map.setVisibleMapRect(.world, animated: false)
        }
        map.delegate = context.coordinator
        viewport.map = map
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let coordinator = context.coordinator
        coordinator.select = select
        coordinator.allowsSelection = !isPicking
        coordinator.setMarkerBreathing(!isPicking && !reduceMotion, on: map)
        if coordinator.points != points {
            coordinator.updatePoints(points, on: map)
        }
        if selectedID == nil {
            for selected in map.selectedAnnotations {
                map.deselectAnnotation(selected, animated: false)
            }
        }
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
    final class Coordinator: NSObject, @preconcurrency MKMapViewDelegate {
        var select: ((UUID) -> Void)?
        var allowsSelection = true
        var points: [Footprint] = []
        var annotations: [UUID: FootprintAnnotation] = [:]
        var focusedID: UUID?
        var highlightID: UUID?
        private var diameter = 8.0
        private var markersBreathe = false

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
            marker.accessibilityLabel = "足迹，" + point.savedAt.formatted(date: .abbreviated, time: .shortened)
            marker.accessibilityIdentifier = "footprint-marker"
            return marker
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            guard let point = view.annotation as? FootprintAnnotation else { return }
            if allowsSelection {
                if markersBreathe { (view as? FootprintMarker)?.flash() }
                select?(point.id)
            } else {
                mapView.deselectAnnotation(point, animated: false)
            }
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
    private var diameter: CGFloat = 8
    private var breathes = false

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
        ring.isHidden = true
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

    override func setSelected(_ selected: Bool, animated: Bool) {
        super.setSelected(selected, animated: animated)
        ring.isHidden = !selected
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
