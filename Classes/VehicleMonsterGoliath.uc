//=============================================================================
// VehicleMonsterGoliath
//
// The Monster Goliath - a Monster (Invasion-compatible) that drives the stock
// ONSHoverTank vehicle. Extends VehicleMonster (which extends Monster), so Invasion
// can spawn it, MonsterController AI handles it, and ScoringValue credits
// the kill. The vehicle is spawned + entered in VehicleMonster.PostBeginPlay.
//=============================================================================
class VehicleMonsterGoliath extends VehicleMonster;

defaultproperties
{
VehicleClass=class'VehicleMonsterVehGoliath'
MonsterName="Monster Goliath"
ScoringValue=10
}
