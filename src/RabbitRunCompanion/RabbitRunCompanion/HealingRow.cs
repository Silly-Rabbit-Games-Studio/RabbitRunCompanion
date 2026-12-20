namespace RabbitRunCompanion;

public sealed record HealingRow(
    string Player, string Target, string Profession, string Skill,
    int Healing, double Hps, int Barrier, double Bps, int DownedHealing);
