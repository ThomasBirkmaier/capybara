import SwiftUI
import MapKit
import CapybaraTraining

/// The route of an imported ride on the map (issue #593): the line in pink, start green, finish
/// white, and the place the finger rests on in the curves. The card's map is still; the button
/// opens it full screen to pan and zoom. The map tiles come from Apple, which so sees the area
/// shown; the route itself never leaves the phone.
struct ActivityMapCard: View {
    let route: [ActivityAnalysis.RoutePoint]
    /// The place the finger rests on in the curves; read only by the map's body, so a move
    /// redraws the map and nothing else on the page (performance review M3).
    let selection: RideSelection

    @State private var showsFullScreen = false

    var body: some View {
        ActivityRouteMap(route: route, selection: selection, isInteractive: false)
            .frame(height: 260)
            .clipShape(RoundedRectangle(cornerRadius: CapyTheme.radiusCard, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                Button {
                    showsFullScreen = true
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.capyLabel.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(width: CapyTheme.minTarget, height: CapyTheme.minTarget)
                        .background(Circle().fill(.regularMaterial))
                }
                .buttonStyle(.plain)
                .padding(CapyTheme.space12)
                .accessibilityLabel(Text("Show the map full screen"))
            }
            .contentShape(Rectangle())
            .onTapGesture { showsFullScreen = true }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Map of the route"))
            .fullScreenCover(isPresented: $showsFullScreen) {
                NavigationStack {
                    ActivityRouteMap(route: route, selection: nil, isInteractive: true)
                        .ignoresSafeArea(edges: .bottom)
                        .navigationTitle("Route")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { showsFullScreen = false }
                            }
                        }
                }
            }
    }
}

/// The map itself, framed on the whole route.
struct ActivityRouteMap: View {
    let route: [ActivityAnalysis.RoutePoint]
    /// Nil on the full-screen map, which shows no marker.
    let selection: RideSelection?
    let isInteractive: Bool
    /// Converted once per route (performance review M3), not on every move of the marker: a move
    /// only runs `body`.
    private let coordinates: [CLLocationCoordinate2D]
    private let frame: MKMapRect

    init(route: [ActivityAnalysis.RoutePoint], selection: RideSelection?, isInteractive: Bool) {
        self.route = route
        self.selection = selection
        self.isInteractive = isInteractive
        coordinates = route.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        frame = Self.frame(of: coordinates)
    }

    /// The route's bounds with a margin, so the line doesn't touch the edges.
    private static func frame(of coordinates: [CLLocationCoordinate2D]) -> MKMapRect {
        let points = coordinates.map(MKMapPoint.init)
        guard let first = points.first else { return .world }
        var rect = MKMapRect(origin: first, size: MKMapSize(width: 0, height: 0))
        for point in points.dropFirst() {
            rect = rect.union(MKMapRect(origin: point, size: MKMapSize(width: 0, height: 0)))
        }
        let margin = max(rect.size.width, rect.size.height, 2_000) * 0.15
        return rect.insetBy(dx: -margin, dy: -margin)
    }

    private var selected: ActivityAnalysis.RoutePoint? {
        selection?.second.flatMap { ActivityAnalysis.position(at: $0, in: route) }
    }

    var body: some View {
        Map(initialPosition: .rect(frame), interactionModes: isInteractive ? .all : []) {
            MapPolyline(coordinates: coordinates)
                .stroke(CapyTheme.accentAlt, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            if let start = coordinates.first {
                Annotation("Start", coordinate: start, anchor: .center) {
                    marker(fill: CapyTheme.success, ring: .white, size: 12)
                }
                .annotationTitles(.hidden)
            }
            if let finish = coordinates.last, coordinates.count > 1 {
                Annotation("Finish", coordinate: finish, anchor: .center) {
                    marker(fill: .white, ring: CapyTheme.accentAlt, size: 14)
                }
                .annotationTitles(.hidden)
            }
            if let selected {
                Annotation(
                    "Here",
                    coordinate: CLLocationCoordinate2D(latitude: selected.latitude, longitude: selected.longitude),
                    anchor: .center
                ) {
                    marker(fill: CapyTheme.accent, ring: .white, size: 16)
                }
                .annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
        .mapControls {
            if isInteractive {
                MapCompass()
                MapScaleView()
            }
        }
    }

    private func marker(fill: Color, ring: Color, size: CGFloat) -> some View {
        Circle()
            .fill(fill)
            .frame(width: size, height: size)
            .overlay(Circle().stroke(ring, lineWidth: 2.5))
            .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
    }
}
