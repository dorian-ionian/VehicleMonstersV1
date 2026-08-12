//=============================================================================
// VehicleMonsterHellbender
//
// The Monster Hellbender - a Monster (Invasion-compatible) that drives the stock
// ONSPRV vehicle. Extends VehicleMonster (which extends Monster), so Invasion
// can spawn it, MonsterController AI handles it, and ScoringValue credits
// the kill. The vehicle is spawned + entered in VehicleMonster.PostBeginPlay.
//=============================================================================
class VehicleMonsterHellbender extends VehicleMonster;

defaultproperties
{
VehicleClass=class'VehicleMonsterVehHellbender'
MonsterName="Monster Hellbender"
ScoringValue=10
}
