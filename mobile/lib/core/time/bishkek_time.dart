const bishkekUtcOffset = Duration(hours: 6);

/// Converts an instant to its wall-clock representation in Asia/Bishkek.
/// Kyrgyzstan uses UTC+6 year-round and has no daylight-saving transitions.
DateTime bishkekTime(DateTime value) => value.toUtc().add(bishkekUtcOffset);

DateTime bishkekNow() => bishkekTime(DateTime.now());
