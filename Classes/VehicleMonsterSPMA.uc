//=============================================================================
// VehicleMonsterSPMA
//
// The Monster SPMA - a Monster (Invasion-compatible) that drives the stock
// ONSArtillery vehicle. Extends VehicleMonster (which extends Monster), so Invasion
// can spawn it, MonsterController AI handles it, and ScoringValue credits
// the kill. The vehicle is spawned + entered in VehicleMonster.PostBeginPlay.
//=============================================================================
class VehicleMonsterSPMA extends VehicleMonster;

defaultproperties
{
VehicleClass=class'VehicleMonsterVehSPMA'
MonsterName="Monster SPMA"
ScoringValue=10
}
