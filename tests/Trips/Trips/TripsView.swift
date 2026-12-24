import SwiftUI

struct Trip: Identifiable {
    let id = UUID()
    let city: String
    let dates: String
    let symbol: String
    let color: Color
}

struct TripsView: View {
    let trips = [
        Trip(city: "Lisbon", dates: "3 – 9 May", symbol: "sun.max.fill", color: .orange),
        Trip(city: "Kyoto", dates: "12 – 24 June", symbol: "leaf.fill", color: .green),
        Trip(city: "Oslo", dates: "2 – 6 September", symbol: "sailboat.fill", color: .blue),
        Trip(city: "Chamonix", dates: "20 – 27 December", symbol: "snowflake", color: .cyan),
    ]

    var body: some View {
        NavigationStack {
            List(trips) { trip in
                Label {
                    VStack(alignment: .leading) {
                        Text(trip.city).font(.headline)
                        Text(trip.dates).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: trip.symbol)
                        .foregroundStyle(trip.color)
                }
                .padding(.vertical, 6)
            }
            .navigationTitle("Trips")
        }
    }
}

#Preview("Trips") {
    TripsView()
}
