//=============================================================================
// VehicleMonsterLeviathan
//
// The Monster Leviathan - a Monster (Invasion-compatible) that drives the stock
// ONSMobileAssaultStation vehicle. Extends VehicleMonster (which extends Monster), so Invasion
// can spawn it, MonsterController AI handles it, and ScoringValue credits
// the kill. The vehicle is spawned + entered in VehicleMonster.PostBeginPlay.
//=============================================================================
class VehicleMonsterLeviathan extends VehicleMonster;

defaultproperties
{
VehicleClass=class'VehicleMonsterVehLeviathan'
MonsterName="Monster Leviathan"
ScoringValue=10
}
