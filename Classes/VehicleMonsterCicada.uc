//=============================================================================
// VehicleMonsterCicada
//
// The Monster Cicada - a Monster (Invasion-compatible) that drives the stock
// ONSAttackCraft vehicle. Extends VehicleMonster (which extends Monster), so Invasion
// can spawn it, MonsterController AI handles it, and ScoringValue credits
// the kill. The vehicle is spawned + entered in VehicleMonster.PostBeginPlay.
//=============================================================================
class VehicleMonsterCicada extends VehicleMonster;

defaultproperties
{
VehicleClass=class'VehicleMonsterVehCicada'
MonsterName="Monster Cicada"
ScoringValue=10
}
