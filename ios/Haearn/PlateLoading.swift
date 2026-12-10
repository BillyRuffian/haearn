import SwiftUI

struct PlateLoadingStandard: Decodable {
    struct Plate: Decodable {
        let weight: Double
        let color: String
        let height: CGFloat
        let width: CGFloat
    }

    struct Stack {
        let plate: Plate
        let count: Int
    }

    enum Plan {
        case belowBar
        case oversized
        case load(total: Double, stacks: [Stack], exact: Bool)
    }

    static let byUnit: [String: Self] = {
        guard let url = Bundle.main.url(forResource: "plate_loading", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let standards = try? JSONDecoder().decode([String: Self].self, from: data) else { return [:] }
        return standards
    }()

    let barWeight: Double
    let increment: Double
    let practicalCount: Int
    let maximumCount: Int
    let plates: [Plate]

    func plan(for target: Double) -> Plan? {
        guard target.isFinite, target > 0, let heaviest = plates.first else { return nil }
        guard target >= barWeight else { return .belowBar }

        let loadPerSide = (target - barWeight) / 2
        guard loadPerSide <= heaviest.weight * Double(maximumCount) else { return .oversized }

        // Every standard plate is a multiple of the lightest plate. Find the
        // fewest plates for the closest symmetric load at or below the target.
        let steps = Int(loadPerSide / increment)
        let weights = plates.map { Int($0.weight / increment) }
        var minimum = Array(repeating: steps + 1, count: steps + 1)
        var choices = Array(repeating: 0, count: steps + 1)
        minimum[0] = 0
        for step in 0..<steps {
            let next = step + 1
            for (index, weight) in weights.enumerated() where weight <= next {
                let count = minimum[next - weight] + 1
                if count < minimum[next] {
                    minimum[next] = count
                    choices[next] = index
                }
            }
        }

        var counts = Array(repeating: 0, count: plates.count)
        var remaining = steps
        while remaining > 0 {
            let plate = choices[remaining]
            counts[plate] += 1
            remaining -= weights[plate]
        }

        let total = barWeight + Double(steps) * increment * 2
        let stacks = zip(plates, counts).compactMap { $1 > 0 ? Stack(plate: $0, count: $1) : nil }
        return .load(total: total, stacks: stacks, exact: total == target)
    }
}

struct PlateLoadingGuide: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let standard: PlateLoadingStandard
    let plan: PlateLoadingStandard.Plan
    let unit: String

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            switch plan {
            case .belowBar:
                warning("Target is below the assumed \(formatted(standard.barWeight)) bar.")
            case .oversized:
                warning("Target is beyond the guide’s loading range.")
            case let .load(total, stacks, exact):
                if stacks.isEmpty {
                    Text("Bar only").font(.subheadline.weight(.semibold))
                } else {
                    plateGraphic(stacks)
                    Text(stacks.map { "\($0.count) × \(formatted($0.plate.weight))" }.joined(separator: " + "))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .accessibilityIdentifier("plate-loading-breakdown")
                }

                let totalText = exact ? "Total load: \(formatted(total))" : "Closest load without going over: \(formatted(total))"
                Text(totalText).font(.subheadline.monospacedDigit())
                    .accessibilityIdentifier("plate-loading-total")
                Text("\(formatted(standard.barWeight)) assumed bar").font(.caption).foregroundStyle(.secondary)
                if !exact { warning("Exact load unavailable with these plates.") }
                if stacks.reduce(0, { $0 + $1.count }) > standard.practicalCount {
                    warning("More than \(standard.practicalCount) plates per side may be impractical.")
                }
            }
        }
        .padding(.vertical, 3)
    }

    private func formatted(_ weight: Double) -> String {
        "\(weight.formatted()) \(unit)"
    }

    private func warning(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle")
            .font(.caption)
            .foregroundStyle(Color.orange)
    }

    private func plateGraphic(_ stacks: [PlateLoadingStandard.Stack]) -> some View {
        let visible = stacks.flatMap { Array(repeating: $0.plate, count: min($0.count, standard.practicalCount)) }
            .prefix(standard.practicalCount)
        let remaining = stacks.reduce(0, { $0 + $1.count }) - visible.count
        return HStack(spacing: 2) {
            RoundedRectangle(cornerRadius: 2).fill(.secondary).frame(width: 8, height: 25)
            ForEach(Array(visible.enumerated()), id: \.offset) { _, plate in
                RoundedRectangle(cornerRadius: 2)
                    .fill(plateColor(plate.color).gradient)
                    .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(.primary.opacity(0.12)) }
                    .frame(width: plate.width, height: plate.height)
            }
            RoundedRectangle(cornerRadius: 2).fill(.secondary.opacity(0.65)).frame(width: 24, height: 13)
            if remaining > 0 {
                Text("+\(remaining)").font(.caption2.monospacedDigit()).padding(.leading, 4)
            }
        }
        .frame(minHeight: 48)
        .padding(7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityHidden(true)
        .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: visible.map(\.weight))
    }

    private func plateColor(_ color: String) -> Color {
        guard let rgb = UInt32(color.dropFirst(), radix: 16) else { return .secondary }
        return Color(red: Double((rgb >> 16) & 255) / 255,
                     green: Double((rgb >> 8) & 255) / 255,
                     blue: Double(rgb & 255) / 255)
    }
}
