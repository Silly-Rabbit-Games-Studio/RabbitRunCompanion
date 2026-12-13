using System;

namespace RabbitRunCompanion.Statistics;

public sealed record RealTimeEntry(
    long Sequence,
    DateTimeOffset Time,
    string Source,
    string Category,
    string Actor,
    string Target,
    string Summary,
    string Status);
