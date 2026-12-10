import Foundation

enum PlanningWeightUnit: String {
    case kg, lbs

    private static let kilogramsPerPound = 0.45359237

    func kilograms(from value: Double) -> Double {
        self == .lbs ? value * Self.kilogramsPerPound : value
    }

    func formatted(kilograms: Double, locale: Locale = .current) -> String {
        let value = self == .lbs ? kilograms / Self.kilogramsPerPound : kilograms
        return value.formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(locale))
    }
}

struct AccountPreferences: Codable {
    var name: String
    var preferredUnit: String
    var defaultRestSeconds: Int
    var defaultGymId: Int?
    var weeklySummaryEmail: Bool
    var strengthScoringSex: String?
    var notifyAiAnalysisPush: Bool

    enum CodingKeys: String, CodingKey {
        case name, preferredUnit, defaultRestSeconds, defaultGymId, weeklySummaryEmail, strengthScoringSex, notifyAiAnalysisPush
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(name, forKey: .name)
        try values.encode(preferredUnit, forKey: .preferredUnit)
        try values.encode(defaultRestSeconds, forKey: .defaultRestSeconds)
        try values.encode(defaultGymId, forKey: .defaultGymId)
        try values.encode(weeklySummaryEmail, forKey: .weeklySummaryEmail)
        try values.encode(strengthScoringSex, forKey: .strengthScoringSex)
        try values.encode(notifyAiAnalysisPush, forKey: .notifyAiAnalysisPush)
    }
}

struct TrainingTemplate: Decodable, Identifiable {
    let id: Int
    let name: String
    let description: String?
    let pinned: Bool
    let blocks: [Block]?
    let archivedExercises: [Entry]?

    struct Block: Decodable, Identifiable {
        let id: Int
        let restSeconds: Int?
        let exercises: [Entry]
    }

    struct Entry: Decodable, Identifiable {
        let id: Int
        let exerciseId: Int
        let name: String
        let machineId: Int?
        let machine: String?
        let targetSets: Int?
        let targetReps: Int?
        let targetWeightKg: Double?
        let persistentNotes: String?
    }
}

struct TemplateDraft: Encodable {
    var name = ""
    var description = ""
    var pinned = false
}

struct TemplateExerciseDraft: Encodable {
    var exerciseId: Int
    var machineId: Int?
    var blockId: Int?
    var targetSets: Int?
    var targetReps: Int?
    var targetWeightKg: Double?
    var persistentNotes = ""

    enum CodingKeys: String, CodingKey {
        case exerciseId, machineId, blockId, targetSets, targetReps, targetWeightKg, persistentNotes
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(exerciseId, forKey: .exerciseId)
        try values.encode(machineId, forKey: .machineId)
        try values.encode(blockId, forKey: .blockId)
        try values.encode(targetSets, forKey: .targetSets)
        try values.encode(targetReps, forKey: .targetReps)
        try values.encode(targetWeightKg, forKey: .targetWeightKg)
        try values.encode(persistentNotes, forKey: .persistentNotes)
    }
}

struct TrainingProgram: Decodable, Identifiable {
    let id: Int
    let name: String
    let description: String?
    let weeksCount: Int
    let sessions: [Session]?
    let cycles: [Cycle]?

    struct Session: Decodable, Identifiable {
        let id: Int
        let name: String?
        let displayName: String
        let notes: String?
        let weekNumber: Int
        let weekday: Int
        let workoutTemplateId: Int
        let templateName: String
        let volumePercent: Double
        let intensityPercent: Double
    }

    struct Cycle: Decodable, Identifiable {
        let id: Int
        let startsOn: String
        let endsOn: String
        let status: String
        let completionRate: Int
        let adherenceScore: Int?
    }
}

struct ProgramDraft: Encodable {
    var name = ""
    var description = ""
    var weeksCount = 4
}

struct ProgramSessionDraft: Encodable {
    var workoutTemplateId: Int
    var name = ""
    var notes = ""
    var weekNumber = 1
    var weekday = 1
    var volumePercent = 100.0
    var intensityPercent = 100.0
}

struct TrainingToday: Decodable {
    let date: String
    let programName: String?
    let cycleId: Int?
    let sessions: [Session]

    struct Session: Decodable, Identifiable {
        let id: Int
        let displayName: String
        let templateName: String
        let status: String
        let workoutId: Int?
        let adherenceScore: Int?
        let skipReason: String?
        let volumePercent: Double
        let intensityPercent: Double
        let prescription: [Prescription]
    }

    struct Prescription: Decodable, Identifiable {
        let templateExerciseId: Int
        let exerciseName: String
        let machineName: String?
        let targetSets: Int
        let targetReps: Int?
        let targetWeightKg: Double
        let notes: String?
        var id: Int { templateExerciseId }
    }
}

struct SessionExecutionDraft: Encodable {
    var gymId: Int? = nil
    var volumePercent: Double? = nil
    var intensityPercent: Double? = nil
    var adjustmentReason: String? = nil
    var adjustmentNotes: String? = nil
    var skipReason: String? = nil
    var skipNotes: String? = nil
}

enum ProgramDate {
    static func day(_ date: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static let weekdays = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]

    static func date(_ day: String) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        let components = DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)
        return Calendar(identifier: .gregorian).date(from: components)
    }

    static func display(_ day: String) -> String {
        guard let date = date(day) else { return day }
        return date.formatted(.dateTime.day().month(.abbreviated).year())
    }
}
