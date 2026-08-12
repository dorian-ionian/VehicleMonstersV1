//=============================================================================
// VehicleMonsterManta
//
// The Monster Manta - a Monster (Invasion-compatible) that drives the stock
// ONSHoverBike vehicle. Extends VehicleMonster (which extends Monster), so Invasion
// can spawn it, MonsterController AI handles it, and ScoringValue credits
// the kill. The vehicle is spawned + entered in VehicleMonster.PostBeginPlay.
//=============================================================================
class VehicleMonsterManta extends VehicleMonster;

defaultproperties
{
VehicleClass=class'VehicleMonsterVehManta'
MonsterName="Monster Manta"
ScoringValue=10
}
