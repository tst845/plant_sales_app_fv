// lib/models/units.dart
/// Агрегатное состояние препаративной формы.
/// Определяется по аббревиатуре формы (СЭ → liquid, ВДГ → solid и т.д.).
enum AggregateState { liquid, solid, tablet, unknown }

/// Базис концентрации действующего вещества.
/// perVolume — г/л, perMass — г/кг, perTablet — г/таб.,
/// percentVolume / percentMass — процентная запись (×10 при пересчёте).
enum UnitBasis { perVolume, perMass, percentVolume, percentMass, perTablet, unknown }