//=============================================================================
// VehicleMonsterShockTank
//
// The Monster Shock Tank - a Monster (Invasion-compatible) that drives the stock
// ONSShockTank vehicle. Extends VehicleMonster (which extends Monster), so Invasion
// can spawn it, MonsterController AI handles it, and ScoringValue credits
// the kill. The vehicle is spawned + entered in VehicleMonster.PostBeginPlay.
//=============================================================================
class VehicleMonsterShockTank extends VehicleMonster;

defaultproperties
{
VehicleClass=class'VehicleMonsterVehShockTank'
MonsterName="Monster Shock Tank"
ScoringValue=10
}
