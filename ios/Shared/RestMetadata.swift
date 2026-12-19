import AlarmKit

/// Shared by the app (which schedules the rest timer) and the widget (which draws its countdown).
nonisolated struct RestMetadata: AlarmMetadata {}
