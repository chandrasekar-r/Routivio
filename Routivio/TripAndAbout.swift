import SwiftUI

extension Station {
    @ViewBuilder var trip: some View {
        let live = feed.selectedVehicle
        let details = feed.selectedTrip
        if let line = live?.line ?? details?.line {
            HStack {
                Ticket(line:line)
                Text(line.product.title).bold()
                Spacer()
                Timing(seconds:live?.delay)
            }
            Text(live?.direction ?? details?.direction ?? "").font(.title.bold()).tracking(-0.8)
            if let name = line.operatorName { caption(name) }
            if let bus = live, let composition = CarComposition.of(bus) {
                CompositionStrip(composition: composition, color: Color(line.paint))
            }
            let board = feed.departures.first { $0.tripID == feed.selectedVehicleID }
            let tripNotices = (details?.service.notices ?? []) + (live?.service.notices ?? []) + (board?.service.notices ?? [])
            ServiceNotes(info: ServiceInformation(occupancy: details?.service.occupancy ?? live?.service.occupancy ?? board?.service.occupancy,
                                                  notices: Array(Set(tripNotices)).sorted()),
                         showOccupancy: details?.isCancelled != true)
            if details?.isCancelled == true {
                Label("Trip cancelled", systemImage: "xmark.circle").foregroundStyle(.orange)
            }
            if let bus = live, details?.isCancelled != true {
                if let stop = bus.nextStop {
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Label("Next stop", systemImage: "location.north.circle.fill")
                                .font(.caption.bold()).foregroundStyle(Color.lime)
                            Text(stop.name).font(.headline)
                        }
                        Spacer()
                        if let date = stop.effectiveDate {
                            VStack(alignment: .trailing) {
                                Text(date,style:.time).bold()
                                if date > .now { Text(date,style:.relative).font(.caption).foregroundStyle(Color.muted) }
                            }.monospacedDigit()
                        }
                    }.row(selected: true)
                }
                let following = feed.followedVehicleID == bus.id
                Button {
                    if following {
                        feed.followedVehicleID = nil
                    } else {
                        feed.startFollowing(bus, exit: nil)
                        feed.activeSheet = nil
                    }
                } label: {
                    Label(following ? "Following · tap to stop" : "Follow vehicle",
                          systemImage: following ? "location.slash.fill" : "location.north.fill").primaryAction()
                }.accessibilityValue(following ? "On" : "Off")
                if let details, let next = details.stopovers.firstIndex(where: { $0.stopID == bus.nextStop?.stopID }) {
                    let exits = Array(details.stopovers.dropFirst(next).filter { !$0.isCancelled }.enumerated())
                    if !exits.isEmpty {
                        Menu("Choose where to get off") {
                            ForEach(exits, id: \.offset) { _, stop in
                                Button(stop.name) {
                                    feed.startFollowing(bus, exit: stop)
                                    feed.activeSheet = nil
                                }
                            }
                        }.row()
                    }
                }
            }
            if let id = live?.id ?? details?.id {
                ShareLink(item: transitShareURL(kind: live == nil ? "trip" : "vehicle", id: id)) {
                    Label(live == nil ? "Share trip" : "Share vehicle", systemImage: "square.and.arrow.up").row()
                }
            }
            Button { feed.focusOnSelectedTrip() } label: {
                Label("Show trip on map",systemImage:"map").frame(maxWidth:.infinity,minHeight:44)
            }
        }
        if feed.isLoadingTrip { ProgressView("Loading stops") }
        else if let details {
            caption("\(details.stopovers.count) stops")
            ForEach(Array(details.stopovers.enumerated()),id:\.offset) { index, stop in
                HStack(spacing:14) {
                    VStack(spacing:0) {
                        Rectangle().opacity(index == 0 ? 0 : 0.35)
                        Circle().stroke(lineWidth:3).frame(width:9,height:9)
                        Rectangle().opacity(index+1 == details.stopovers.count ? 0 : 0.35)
                    }.foregroundStyle(Color.lime).frame(width:2,height:52)
                    VStack(alignment:.leading) {
                        Text(stop.name).font(.headline)
                        if stop.platformChanged, let platform = stop.platform, let planned = stop.plannedPlatform {
                            Text("Platform changed from \(planned) to \(platform)").font(.caption).foregroundStyle(.orange)
                        } else if let p = stop.platform ?? stop.plannedPlatform { caption("Platform " + p) }
                        ServiceNotes(info: stop.service, showOccupancy: !stop.isCancelled)
                    }
                    Spacer()
                    VStack(alignment:.trailing) {
                        if let date = stop.effectiveDate { Text(date,style:.time).monospacedDigit() }
                        if stop.isCancelled { Text("Stop cancelled").font(.caption.bold()).foregroundStyle(.orange) }
                        else { Timing(seconds:stop.delay) }
                    }
                }.padding(.horizontal,8)
            }
        } else if live == nil { Text("Trip unavailable. Pull down to retry.") }
    }

    @ViewBuilder var about: some View {
        HStack(spacing: 12) {
            RoutivioMark(size: 54)
            Text("Transit in motion").font(.title2.bold()).foregroundStyle(Color.lime)
        }
        Text("Vehicles move between reported positions. Timing and turns are estimates. Last known means the latest refresh failed.")
        Text("Privacy").font(.headline)
        Text("GPS runs in the foreground. Transit searches send visible map bounds, nearby coordinates or journey endpoints to transport.rest in Berlin or Transitous in other regions. Apple handles maps, city lookups at the map center, place searches, driving and walking routes. Weather uses an approximate location. Routivio stores no location history.")
        Text("In Berlin, Routivio uses BVG vehicle positions first. Live VBB indicates the backup feed for the same map area.")
        Text("Outside Berlin, positions are estimated along routes using timetables and available delay updates. Coverage varies by operator. Times use your device time zone.")
        Link("Transitous data sources", destination:URL(string:"https://transitous.org/sources/")!).row()
        Link("© OpenStreetMap contributors", destination:URL(string:"https://www.openstreetmap.org/copyright")!).row()
        Link("BVG vehicle radar",destination:URL(string:"https://v6.bvg.transport.rest/")!).row()
        Link("VBB data via transport.rest",destination:URL(string:"https://v6.vbb.transport.rest/")!).row()
        Link("Weather by Open-Meteo",destination:URL(string:"https://open-meteo.com/")!).row()
        Link("Inspired by Mini Germany 3D",destination:URL(string:"https://minigermany3d.com/")!).row()
    }
}

/// Car layout of a train: one block per car or articulated section, lead car first.
struct CompositionStrip: View {
    let composition: CarComposition
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: composition.articulated ? 1.5 : 4) {
                ForEach(0..<composition.cars, id: \.self) { index in
                    let lead = index == 0, tail = index == composition.cars - 1
                    UnevenRoundedRectangle(topLeadingRadius: lead ? 7 : 2, bottomLeadingRadius: lead ? 7 : 2,
                                           bottomTrailingRadius: tail ? 7 : 2, topTrailingRadius: tail ? 7 : 2,
                                           style: .continuous)
                        .fill(color)
                        .frame(maxWidth: 36).frame(height: 13)
                }
            }
            Text(composition.caption).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(composition.caption)
    }
}
