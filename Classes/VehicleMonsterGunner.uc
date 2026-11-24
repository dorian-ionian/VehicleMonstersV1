//=============================================================================
// VehicleMonsterGunner
//
// A monster that OCCUPIES a passenger seat (turret/gunner seat) of a
// VehicleMonster's vehicle, so players/bots can never take those seats, and
// the vehicle's secondary weapons fire at enemies on their own.
//
// This is a plain Monster pawn with NO vehicle (VehicleClass=None - the base
// class only spawns/enters a vehicle when VehicleClass is set). The vehicle
// shell spawns one of these per WeaponPawn seat and drives it into the seat
// via the stock TryToDrive path (see VehicleMonster.FillSeats).
//
// Deliberately NOT counted as a wave monster: after KDriverEnter the pawn's
// Controller is left None (we do NOT re-link it like the main driver), so
// InvasionPro's NumHostileMonsters() never sees it. It dies silently when
// the vehicle dies (VehicleMonster.KillGunners) - the main driver's death
// carries the kill credit.
//=============================================================================
class VehicleMonsterGunner extends VehicleMonster;

var bool bWasSeated; // became a seat occupant at least once

//The gunner must NEVER walk around: if it ever loses its seat (the turret
//weapon pawn is destroyed/ejected by damage, the vehicle is destroyed in a
//path that skipped KillGunners, etc.) it is destroyed immediately instead
//of falling to the ground and running off. It has no value on foot.
//
//VISIBILITY (2026-08-08): gunners are VISIBLE + client-simulated per user
//request - the monsters should be seen sitting in the turret seats. The
//"falling out" problem is solved by the no-eject seat subclasses
//(VehicleMonsterSeat*) which refuse KDriverLeave for monster drivers, so
//the client sim never gets an ejected falling pawn.
function Tick(float DT)
{
	Super.Tick(DT);

	if ( Role != ROLE_Authority || bDeleteMe )
		return;

	if ( DrivenVehicle != None )
		bWasSeated = true;

	//Ejected or the seat is gone: remove the pawn (no escape, no corpse
	//running around). KillGunners normally handles this at vehicle death,
	//this covers every other detach/eject path.
	if ( bWasSeated && ( DrivenVehicle == None || DrivenVehicle.bDeleteMe ) )
		Destroy();
}

defaultproperties
{
	MonsterName="Monster Gunner"
	ScoringValue=0
	//VehicleClass=None (inherited) - no vehicle of its own
}
