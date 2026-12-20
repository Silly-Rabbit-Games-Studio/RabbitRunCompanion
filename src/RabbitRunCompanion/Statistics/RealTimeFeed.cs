using System;
using System.Collections.Generic;
using System.Globalization;
using System.Threading;
using RabbitRunCompanion.Core;

namespace RabbitRunCompanion.Statistics;

public sealed class RealTimeFeed
{
    private readonly object _sync = new();
    private readonly int _capacity;
    private readonly List<RealTimeEntry> _entries;
    private long _sequence;

    public RealTimeFeed(int capacity = 500)
    {
        if (capacity < 1)
            throw new ArgumentOutOfRangeException(nameof(capacity));
        _capacity = capacity;
        _entries = new List<RealTimeEntry>(capacity);
    }

    public int Count
    {
        get { lock (_sync) return _entries.Count; }
    }

    public void Append(NormalizedCombatEvent record)
    {
        RealTimeEntry entry = ToEntry(record, Interlocked.Increment(ref _sequence));
        lock (_sync)
        {
            if (record.Kind == NormalizedEventKind.Connection &&
                _entries.Count > 0 &&
                EquivalentConnection(_entries[^1], entry))
                return;
            _entries.Add(entry);
            int excess = _entries.Count - _capacity;
            if (excess > 0)
                _entries.RemoveRange(0, excess);
        }
    }

    public IReadOnlyList<RealTimeEntry> Snapshot()
    {
        lock (_sync)
            return _entries.ToArray();
    }

    public void Clear()
    {
        lock (_sync)
            _entries.Clear();
    }

    private static bool EquivalentConnection(RealTimeEntry left, RealTimeEntry right) =>
        left.Source == right.Source &&
        left.Category == right.Category &&
        left.Status == right.Status;

    private static RealTimeEntry ToEntry(NormalizedCombatEvent record, long sequence)
    {
        string actor = record.Actor?.DisplayName ?? string.Empty;
        string target = record.Target?.DisplayName ?? string.Empty;
        string summary = record.Kind switch
        {
            NormalizedEventKind.Damage => Loc.F("{0} damage", record.Amount.ToString("N0", CultureInfo.InvariantCulture)),
            NormalizedEventKind.Healing => Loc.F("{0} healing", record.Amount.ToString("N0", CultureInfo.InvariantCulture)),
            NormalizedEventKind.Barrier => Loc.F("{0} barrier", record.Amount.ToString("N0", CultureInfo.InvariantCulture)),
            NormalizedEventKind.Boon => Loc.F("{0}: {1} ms", record.SkillName, record.DurationMilliseconds.ToString("N0", CultureInfo.InvariantCulture)),
            NormalizedEventKind.Agent => Loc.F("Observed {0}", actor),
            NormalizedEventKind.GroupJoin => Loc.F("{0} joined", actor),
            NormalizedEventKind.GroupUpdate => Loc.F("{0} updated", actor),
            NormalizedEventKind.GroupLeave => Loc.F("{0} left", actor),
            _ => string.IsNullOrWhiteSpace(record.Status) ? record.Kind.ToString() : record.Status
        };
        return new RealTimeEntry(
            sequence,
            record.ReceivedAt,
            record.Source,
            record.Kind.ToString(),
            actor,
            target,
            summary,
            record.Status);
    }
}
