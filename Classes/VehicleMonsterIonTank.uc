//=============================================================================
// VehicleMonsterIonTank
//
// The Monster Ion Tank - a Monster (Invasion-compatible) that drives the stock
// ONSHoverTank_IonPlasma vehicle. Extends VehicleMonster (which extends Monster), so Invasion
// can spawn it, MonsterController AI handles it, and ScoringValue credits
// the kill. The vehicle is spawned + entered in VehicleMonster.PostBeginPlay.
//=============================================================================
class VehicleMonsterIonTank extends VehicleMonster;

defaultproperties
{
VehicleClass=class'VehicleMonsterVehIonTank'
MonsterName="Monster Ion Tank"
ScoringValue=10
}
