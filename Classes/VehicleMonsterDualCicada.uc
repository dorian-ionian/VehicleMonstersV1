//=============================================================================
// VehicleMonsterDualCicada
//
// The Monster Dual Cicada - a Monster (Invasion-compatible) that drives the stock
// ONSDualAttackCraft vehicle. Extends VehicleMonster (which extends Monster), so Invasion
// can spawn it, MonsterController AI handles it, and ScoringValue credits
// the kill. The vehicle is spawned + entered in VehicleMonster.PostBeginPlay.
//=============================================================================
class VehicleMonsterDualCicada extends VehicleMonster;

defaultproperties
{
VehicleClass=class'VehicleMonsterVehDualCicada'
MonsterName="Monster Dual Cicada"
ScoringValue=10
}
