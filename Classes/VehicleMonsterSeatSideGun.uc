//=============================================================================
// VehicleMonsterSeatSideGun - Hellbender side-gun seat.
//
// Monster seat occupants NEVER eject. Stock ONSWeaponPawn.KDriverLeave
// ejects the driver when the vehicle flips, gets EMP'd, or the seat/turret
// is destroyed - the ejected gunner pawn then visibly FALLS out on clients
// (client-side sim plays Jump/Land until the server destroys it). This
// subclass refuses non-forced leaves so turrets stay manned, and on forced
// leave (seat/vehicle destruction) removes the gunner silently instead.
// Wired into VehicleMonsterVehHellbender via PassengerWeapons.
//=============================================================================
class VehicleMonsterSeatSideGun extends ONSPRVSideGunPawn;

//The seat entry (native possess) clears the gun's Instigator - re-assert
//it AFTER entry so projectiles report the MAIN driver monster (a Monster
//pawn with a controller -> InvasionPro scaling + kill credit work; a None
//instigator spams "Accessed None 'Instigator'" on every shot).
//Only monster gunners may take a seat (bots call TryToDrive too).
function bool TryToDrive(Pawn P)
{
	if ( P == None || !P.IsA('VehicleMonster') )
		return false;
	return Super.TryToDrive(P);
}

function KDriverEnter(Pawn P)
{
	Super.KDriverEnter(P);
	if ( VehicleBase != None && VehicleBase.Driver != None )
	{
		Instigator = VehicleBase.Driver;
		if ( Gun != None )
			Gun.Instigator = VehicleBase.Driver;
	}
}

function bool KDriverLeave(bool bForceLeave)
{
	//Monster seat occupants NEVER eject (flip recovery, EMP, squad swaps):
	//refuse non-forced leaves so the seat stays manned. On forced leave
	//(seat or vehicle being destroyed) remove the gunner + its controller
	//silently - no Died() so InvasionPro never scores it.
	if ( Driver != None && VehicleMonster(Driver) != None )
	{
		if ( bForceLeave )
		{
			if ( Controller != None )
			{
				Controller.Pawn = None;
				Controller.Destroy();
			}
			if ( Driver != None && !Driver.bDeleteMe )
				Driver.Destroy();
			Driver = None;
			Controller = None;
		}
		return false;
	}
	return Super.KDriverLeave(bForceLeave);
}

defaultproperties
{
}
