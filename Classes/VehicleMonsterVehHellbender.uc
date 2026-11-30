//=============================================================================
// VehicleMonsterVehHellbender - drivable shell for VehicleMonsterHellbender.
// A stock ONSPRV with monster-specific damage/entry/death handling.
// See VehicleMonsterVehManta for the shared design notes.
//
// ⚠️ CLIENT RENDERING (2026-08-08 A/B PROOF): the 100% STOCK ONSRV moves
// on clients when driven by our monster (no subclass modifications at
// all). All the client-side hacks previously added here (replication
// block, ClientSyncTransform RPC, ClientSyncTimer, Tick-side
// bStationary/bMovable/PHYS_None/lerp, bUpdateSimulatedPosition defaults)
// were REMOVED - the stock native CarState replication handles client
// rendering when nothing fights it. This class is now server-side logic
// only, byte-for-byte identical defaults to stock ONSPRV.
//=============================================================================
class VehicleMonsterVehHellbender extends ONSPRV;

function TakeDamage(int Damage, Pawn instigatedBy, Vector HitLocation, Vector Momentum, class<DamageType> DamageType)
{
	//Ignore environmental and self-inflicted damage (falls, wall impacts).
	//The monster's void rescue handles terrain escapes, and impact
	//self-damage would slowly kill the driver for no reason.
	//Ignore environmental, self-inflicted, and fellow-monster damage.
	//(InvasionPro would crash its Monster(InstigatedBy) scaling on vehicles.)
	if ( instigatedBy == None || instigatedBy == Self || instigatedBy == Driver )
		return;
	if ( instigatedBy != None && instigatedBy.Controller != None
		&& instigatedBy.Controller.IsA('VehicleMonsterController') )
		return;
	if ( instigatedBy != None && Vehicle(instigatedBy) != None
		&& VehicleMonster(Vehicle(instigatedBy).Driver) != None )
		return;

	//Vehicle body damage damages the VEHICLE's own health pool. The
	//driver monster dies when the vehicle is destroyed (see Died()).
	Super.TakeDamage(Damage, instigatedBy, HitLocation, Momentum, DamageType);
}

//When the vehicle is destroyed, kill the driver monster with the killer's
//credit FIRST so InvasionPro scores a proper monster kill (KilledPawn must
//be the monster pawn), then detach so the vehicle's own death isn't scored
//as a monster kill, then explode normally.
function Died(Controller Killer, class<DamageType> damageType, vector HitLocation)
{
	local Pawn D;
	local Controller C;

	if ( bDeleteMe || Level.bLevelChange || bVehicleDestroyed )
		return;

	D = Driver;
	C = Controller;
	//Kill the seat gunners silently (driver's death carries the credit).
	if ( D != None && VehicleMonster(D) != None )
		VehicleMonster(D).KillGunners(Self, Killer);
	//Kill the driver monster, credited to the vehicle's killer.
	if ( D != None && D.Health > 0 )
	{
		D.Health = 0;
		D.Died(Killer, damageType, HitLocation);
	}
	//Guarantee the driver pawn is GONE - never let a driver/passenger
	//"escape" and run around on foot after the vehicle dies.
	if ( D != None && !D.bDeleteMe )
		D.Destroy();

	//Detach: the vehicle's own death must not be scored as a monster
	//kill (stock Died() would also suicide-kill the driver afterwards).
	Driver = None;
	Controller = None;

	Super.Died(Killer, damageType, HitLocation);

	//Clean up the monster's controller.
	if ( C != None )
	{
		C.Pawn = None;
		C.Destroy();
	}
}

//Safety net: EVERY destroy path (not just Died - e.g. EMP'd/flagged
//vehicles that skip Died) kills the driver monster and seat gunners so
//nothing is left running around on foot. Ignored during level transitions.
simulated event Destroyed()
{
	if ( Role == ROLE_Authority && !Level.bLevelChange )
	{
		if ( Driver != None && VehicleMonster(Driver) != None )
		{
			VehicleMonster(Driver).KillGunners(Self, Controller);
			if ( Driver.Health > 0 )
			{
				Driver.Health = 0;
				Driver.Died(Controller, class'DamageType', Location);
			}
			if ( Driver != None && !Driver.bDeleteMe )
				Driver.Destroy();
		}
	}
	Super.Destroyed();
}

function KDriverEnter(Pawn P)
{
	local int i;

	Super.KDriverEnter(P);
	Instigator = Driver; // roadkill credit goes to the monster driver
	//Point the weapons at the monster pawn: projectiles then report the
	//monster as Instigator, so InvasionPro's Monster(InstigatedBy) scaling
	//and kill credit work (a vehicle instigator crashes its ReduceDamage).
	for ( i = 0; i < Weapons.Length; i++ )
		if ( Weapons[i] != None )
			Weapons[i].Instigator = Driver;
	//Passenger turret guns (side/rear gunners) fire via ChooseFireAt and
	//must report the MONSTER as Instigator too - without it they spam
	//Accessed None [Instigator] in AttemptFire.
	for ( i = 0; i < WeaponPawns.Length; i++ )
		if ( WeaponPawns[i] != None && WeaponPawns[i].Gun != None )
			WeaponPawns[i].Gun.Instigator = Driver;
}

//A monster driver NEVER leaves the vehicle (stock ejects the driver when
//the vehicle flips and can't recover). Ejection = death: kill the driver
//and destroy the vehicle so no monster ever runs around on foot.
function bool KDriverLeave(bool bForceLeave)
{
	local bool bRet;
	local Pawn D;
	local Controller C;

	if ( Level.bLevelChange )
	{
		bRet = Super.KDriverLeave(bForceLeave);
		return bRet;
	}

	D = Driver;
	if ( D != None && VehicleMonster(D) != None )
	{
		C = Controller;
		if ( D.Health > 0 )
		{
			D.Health = 0;
			D.Died(C, class'DamageType', Location);
		}
		if ( D != None && !D.bDeleteMe )
			D.Destroy();
		if ( !bDeleteMe )
			Destroy();
		return true;
	}
	return Super.KDriverLeave(bForceLeave);
}

//NO PostNetBeginPlay override! 2026-08-08 A/B PROOF: overriding it as a
//plain (non-simulated) function makes clients SKIP the native ONSRV
//PostNetBeginPlay chassis/wheel setup entirely - wheels freeze while
//turrets move. Weapon instigator wiring moved to KDriverEnter (server-
//side, runs after weapons/weaponpawns exist, proven client-safe).

function bool TryToDrive(Pawn P)
{
	if ( P == None || P.Controller == None || !P.Controller.IsA('VehicleMonsterController') )
		return false;
	return Super.TryToDrive(P);
}

function DriverDied()
{
	local Controller C;

	C = Controller;
	if ( Driver != None )
	{
		Driver.StopDriving(Self);
		Driver.DrivenVehicle = Self;
		if ( C != None )
			Driver.SetOwner(C);
	}
	if ( C != None )
		C.Pawn = Driver;
	//Keep Driver (the dead monster) referenced so other shells can
	//identify this as a monster wreck via Vehicle(instigatedBy).Driver.
	Controller = None;
	bDriving = false;
	Throttle = 0;
	Steering = 0;
	Rise = 0;
	SetTimer(0.1, false);
}

function Timer()
{
	//Wreck cleanup (DriverDied set a 0.1s one-shot timer).
	Destroy();
}

//Byte-for-byte stock ONSPRV defaults - NO replication overrides, NO
//bUpdateSimulatedPosition, NO NetUpdateFrequency/NetPriority changes.
//(2026-08-08 A/B PROOF: the stock vehicle moves on clients; our previous
//custom defaults were part of what broke client rendering.)
//
//PassengerWeapons ONLY differ: the seats are our no-eject subclasses so
//monster gunners never fall out (2026-08-08 - gunners were visibly
//ejected on flips/EMP/turret death).
defaultproperties
{
	PassengerWeapons(0)=(WeaponPawnClass=class'VehicleMonstersV1.VehicleMonsterSeatSideGun',WeaponBone="Dummy01")
	PassengerWeapons(1)=(WeaponPawnClass=class'VehicleMonstersV1.VehicleMonsterSeatRearGun',WeaponBone="Dummy02")
}
