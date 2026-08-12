//=============================================================================
// VehicleMonsterRules
//
// GameRules companion for VehicleMonsters. Prevents VEHICLE MONSTERS from
// dying to ENVIRONMENTAL damage (Killer == None).
//
// WHY: when a monster's vehicle dies from a fall/void/suicide-type source,
// stock TeamGame.ScoreKill dereferences Killer.PlayerReplicationInfo.Team
// ("TeamScoreEvent(Killer.PRI.Team...)") which crashes when Killer is None.
// Stock players never hit this because Pawn.TakeDamage self-assigns the
// victim as its own instigator - but Vehicle.Died's karma path passes the
// literal None through.
//
// IMPORTANT: this protection is NARROWED to vehicle monsters only. Players
// must still be able to die to world damage / roadkills with no attacker.
//=============================================================================
class VehicleMonsterRules extends GameRules;

function bool PreventDeath(Pawn Killed, Controller Killer, class<DamageType> damageType, vector HitLocation)
{
	//Environment death (no killer) - only protect vehicle monsters and
	//their vehicles in games that CRASH on Killer==None (stock TeamGame /
	//SkaarjPack Invasion). InvasionPro and InvasionProMod override
	//ScoreKill/Killed and handle None killers safely, so monsters there
	//must be allowed to die to world damage/culling normally.
	if ( Killer == None && InvasionPro(Level.Game) == None )
	{
		if ( VehicleMonster(Killed) != None )
			return true;
		if ( Vehicle(Killed) != None && Vehicle(Killed).Driver != None
			&& VehicleMonster(Vehicle(Killed).Driver) != None )
			return true;
	}

	return Super.PreventDeath(Killed, Killer, damageType, HitLocation);
}

defaultproperties
{
}
