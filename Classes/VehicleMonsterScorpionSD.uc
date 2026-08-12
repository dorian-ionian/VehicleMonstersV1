//=============================================================================
// VehicleMonsterScorpionSD
//
// The Monster TC-1200 - a Monster (Invasion-compatible) that drives the stock
// ONSGenericSD vehicle. Extends VehicleMonster (which extends Monster), so Invasion
// can spawn it, MonsterController AI handles it, and ScoringValue credits
// the kill. The vehicle is spawned + entered in VehicleMonster.PostBeginPlay.
//=============================================================================
class VehicleMonsterScorpionSD extends VehicleMonster;

defaultproperties
{
VehicleClass=class'VehicleMonsterVehTC1200'
MonsterName="Monster TC-1200"
ScoringValue=10
}
