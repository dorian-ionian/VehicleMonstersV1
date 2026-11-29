//=============================================================================
// VehicleMonsterSeatIonTurret - Ion Tank secondary turret seat.
//
// Monster seat occupants NEVER eject (see VehicleMonsterSeatSideGun for the
// full design notes). Wired into VehicleMonsterVehIonTank via
// PassengerWeapons.
//=============================================================================
class VehicleMonsterSeatIonTurret extends ONSTankSecondaryTurretPawn_IonPlasma;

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
