//=============================================================================
// VehicleMonster
//
// BASE CLASS for all vehicle monsters: a stock UT2004 Monster (so Invasion
// and any Monster-based spawner can spawn/score/control it) that drives a
// stock vehicle.
//
// HOW IT WORKS:
//   * PostBeginPlay spawns the stock vehicle at the monster's location.
//   * After a short delay (karma needs the level settled before a vehicle
//     can spawn), the monster ENTERS the vehicle via the stock
//     TryToDrive(self) path - the exact mechanism bots use to drive
//     Onslaught vehicles.
//   * KDriverEnter transfers the monster's controller to the VEHICLE, so
//     Controller.Pawn becomes the vehicle and the native vehicle AI drives
//     toward MoveTarget while the controller fires via ChooseFireAt.
//   * When the vehicle is destroyed, DriverDied kills the monster driver -
//     Invasion's normal monster-kill scoring (ScoringValue) then applies.
//
// WHY EXTEND MONSTER (not ONSVehicle): Invasion spawns monsters via
// class<Monster>, and scores kills via Monster.ScoringValue. Extending
// Monster keeps this class fully compatible with Invasion's wave spawner,
// MonsterController AI, giblets, scoring and end-of-match handling.
//
// SUBCLASSES must set VehicleClass (the stock vehicle to drive) and
// MonsterName. ScoringValue is optional (Invasion's default is fine).
//=============================================================================
class VehicleMonster extends Monster config(VehicleMonstersV1);

var() class<ONSVehicle> VehicleClass;   // the stock vehicle this monster drives
var() string MonsterName;               // display name
var ONSVehicle MyVehicle;               // spawned vehicle (server)
var bool bTestParked;                   // TEST: stay parked (mutator sets this)
var VehicleMonsterPRI MyPRI;            // fake PRI attached during entry (FortInv pattern)
var int VehicleSpawnTries;             // no fitting spot yet: retries before staying on foot
var int SeatFillTries;                  // 2026-08-08: seat-fill retry counter (cap ~12)
var config bool bDebugSeatLog;          // log why a seat rejects a gunner (only on failed entry)
var int EntryFailTries;                 // failed driver entries into a freshly spawned vehicle (cap 3)
var bool bWasDriving;                   // was seated in a vehicle at least once (escape safety net)
//Driver look as names: replicated object refs resolve to None on a client
//that has not loaded the package, so each side loads these itself.
var string DriverMeshName;
var string DriverBodySkinName;
var string DriverFaceSkinName;
var Mesh DriverMesh;                    // local cache of DriverMeshName
var Material DriverBodySkin;            // local cache of DriverBodySkinName
var Material DriverFaceSkin;            // local cache of DriverFaceSkinName

replication
{
	reliable if (Role == ROLE_Authority)
		DriverMeshName, DriverBodySkinName, DriverFaceSkinName;
}

simulated event PostBeginPlay()
{
	local GameRules R, GR;

	Super.PostBeginPlay();

	if(Role == ROLE_Authority && VehicleClass != None)
	{
		//Fake PRI for the ENTRY call (FortInv pattern - ForMonsterContr
		//attaches UseablePRI + bIsPlayer while calling UsedBy). The stock
		//native KDriverEnter touches C.PlayerReplicationInfo.HasFlag; the
		//vehicle's native driver-stream setup keys off the driver having a
		//PRI. Without one, the client never receives the wheeled-vehicle
		//state stream and the chassis stays frozen at spawn. Attached ONLY
		//during entry, then detached (keeps us off scoreboards).
		EnsureEntryPRI();

		ChooseDriverSkin();

		//Attach VehicleMonsterRules (once - walk the chain to avoid stacking
		//duplicates when the mutator also attaches it). Prevents this monster
		//dying to ENVIRONMENTAL damage (Killer==None), which crashes stock
		//Invasion/TeamGame ScoreKill (they dereference Killer.PRI.Team).
		//This makes the monster self-sufficient - no mutator required.
		if(Level.Game != None)
		{
			R = Level.Game.GameRulesModifiers;
			while(R != None && !R.IsA('VehicleMonsterRules'))
				R = R.NextGameRules;

			if(R == None)
			{
				GR = Spawn(class'VehicleMonsterRules');
				if(GR != None)
				{
					if(Level.Game.GameRulesModifiers == None)
						Level.Game.GameRulesModifiers = GR;
					else
						Level.Game.GameRulesModifiers.AddGameRules(GR);
				}
			}
		}

		//Spawn the vehicle a moment after the monster exists (karma needs
		//the level settled before vehicle spawns succeed). Short timer -
		//kept at 0.2s so the pawn's Controller re-link (done in Timer after
		//TryToDrive, since KDriverEnter's UnPossess clears it) happens before
		//InvasionPro's UpdateMonsterTimer re-counts (~0.2s cadence). If it
		//took longer, NumHostileMonsters() would see the driverless pawn and
		//spawn extra monsters past MaxMonsters.
		SetTimer(0.2, false);
	}
}

simulated function Timer()
{
	local bool bEntered;
	local Controller C;
	local vector SpawnSpot;

	//Seat-fill retry pass (scheduled after the first FillSeats): the vehicle
	//may still be settling (karma) when the first pass runs, so a seat's
	//TryToDrive can fail via NeedsFlip(). Re-run once the vehicle is calm.
	if(Role == ROLE_Authority && MyVehicle != None && VehicleClass != None)
	{
		FillSeats();
		return;
	}

	if(Role == ROLE_Authority && MyVehicle == None && VehicleClass != None)
	{
		//Ghost the monster BEFORE the vehicle spawns: the karma vehicle body
		//spawns exactly where the monster stands and would crush/damage it.
		//StartDriving keeps collision off once seated.
		SetCollision(false, false, false);
		bCollideWorld = false;
		SetPhysics(PHYS_None);

		//Spawn the vehicle at the monster, then drive into it. NO OWNER:
		//stock Vehicle.Died's fallback "Killed(Killer, Controller(Owner),
		//self)" would otherwise re-score the vehicle's death through the
		//monster pawn's controller after the driver was already scored.
		//Pick a spot the vehicle actually FITS (huge vehicles like the
		//Leviathan otherwise spawn embedded in walls/ceilings and get stuck).
		//No fitting spot: spawning anyway embeds the hull, so the monster is
		//killed instead of being left on foot.
		if(!PickVehicleSpot(SpawnSpot))
		{
			VehicleSpawnTries++;
			SetCollision(true, true, true);
			bCollideWorld = true;
			SetPhysics(PHYS_Walking);
			//No fitting spot: kill it now so it cannot walk off.
			TakeDamage(Health + 1000, None, Location, vect(0,0,0), class'Suicided');
			return;
		}
		VehicleSpawnTries = 0;
		MyVehicle = Spawn(VehicleClass, None,, SpawnSpot, Rotation);
		if(MyVehicle != None)
		{
			//Monster has no team (GetTeamNum=255) - unlock the vehicle so entry succeeds.
			MyVehicle.bTeamLocked = false;

			//Blue team (1) so the vehicle's SKINS render: with no team (255)
			//the stock TeamChanged never applies Red/Blue skins, so parts of
			//the hull/turrets stay on their default material - which shows as
			//the missing-texture GREEN online. SetTeamNum (not a direct Team
			//assignment) triggers TeamChanged, which applies BlueSkin to the
			//hull and calls SetTeam on every weapon. Players/bots are team 0
			//(red) in Invasion, so team 1 ALSO blocks link-gun healing and
			//same-team damage blocking. Hostility is unchanged - the monster
			//driver's controller has no team (255) and our shells only accept
			//VehicleMonsterController drivers.
			MyVehicle.SetTeamNum(1);

			//TryToDrive refuses drivers whose controller isn't "a player" -
			//flip bIsPlayer on + attach the fake PRI ONLY for the entry call
			//(FortInv pattern). Detach right after: the controller is a Bot
			//subclass now (the native wheeled replication keys off the
			//controller CLASS, not the flags), and a permanently-attached
			//PRI on a bIsPlayer controller pollutes InvasionProMod's
			//UpdatePlayerGRI player arrays (out-of-bounds spam).
			C = Controller;
			if(C != None)
			{
				C.bIsPlayer = true;
				C.PlayerReplicationInfo = MyPRI;
			}
			bEntered = EnsureEntryPRI() && MyVehicle.TryToDrive(Self);
			if(C != None)
			{
				C.PlayerReplicationInfo = None;
				C.bIsPlayer = false;
			}

			if(bEntered)
			{
				//Re-link the monster pawn's Controller (KDriverEnter's UnPossess
				//cleared it) so InvasionPro's NumHostileMonsters() still counts
				//us alive - this keeps wave MaxMonsters limits respected.
				Controller = MyVehicle.Controller;
				SeatFillTries = 0;   // fresh retry budget for this vehicle
				EntryFailTries = 0;
				//Fill the passenger/turret seats with gunner monsters so
				//players/bots can never take them and the secondary weapons
				//fight on their own (user's preferred behavior).
				FillSeats();
				//Second pass once the karma vehicle has settled - some seats
				//reject entry while the vehicle is still wobbling (NeedsFlip).
				SetTimer(1.5, false);
			}
			else
			{
				//Entry failed: the spawned vehicle is unusable and MyVehicle
				//must not keep pointing at it, or the monster is left standing
				//on foot with no driver and no controller. Destroy it and
				//respawn on the next pass; after 3 failures kill the monster.
				EntryFailTries++;
				MyVehicle.Destroy();
				MyVehicle = None;
				SetCollision(true, true, true);
				bCollideWorld = true;
				SetPhysics(PHYS_Walking);
				if(EntryFailTries >= 3)
				{
					TakeDamage(Health + 1000, None, Location, vect(0,0,0), class'Suicided');
					return;
				}
				SetTimer(1.0, false);
			}
		}
		else
		{
			//Spawn failed (karma not ready?) - restore + retry.
			SetCollision(true, true, true);
			bCollideWorld = true;
			SetPhysics(PHYS_Walking);
			SetTimer(1.0, false);
		}
	}
}

//Same species as ALL monsters (2026-08-08 v17): stock MonsterController
//only accepts a monster as a "hated enemy" when it is a DIFFERENT species
//(SetEnemy's bNewMonsterEnemy requires !SameSpeciesAs) and vanilla
//Invasion.ReduceDamage zeroes same-species damage. Reporting same-species
//makes stock monsters ignore us entirely - no in-fighting, no hatred from
//accidental splash.
function bool SameSpeciesAs(Pawn P)
{
	return ( Monster(P) != None );
}

//Invasion/scoreboard display name.
simulated function string GetMonsterName()
{
	return MonsterName;
}

//=====================================================================
// Spawn-spot checking for the vehicle. Huge vehicles (Leviathan, SPMA,
// tanks) spawn embedded in map geometry if the spot is too tight - they
// get stuck forever and look broken. Candidates: the monster's own spot,
// then every PlayerStart. The first candidate with ceiling + horizontal
// clearance at the vehicle's collision box size wins.
//=====================================================================
function bool PickVehicleSpot(out vector Spot)
{
	local PlayerStart PS;
	local vector Cand;
	local int i;
	local float SideF, CeilF, FlatTol;
	local float HullR, HullH;

	if ( VehicleClass == None )
	{
		Spot = Location;
		return false;
	}

	//Hull bottom is placed on the floor found below each candidate
	//(VehicleSpawnSpot), not on the candidate's own Z: the monster is
	//ghosted ~0.2s after spawning and may still be mid-fall.
	//THREE RELAXATION LEVELS (v24, 2026-08-09): on small/crowded maps
	//(DM especially) NO candidate passes the strict checks - the
	//Leviathan's clearance radius plus every other vehicle's radius covers
	//most of the map, so the old code always hit the unchecked fallback
	//and embedded. Each level relaxes fit tolerances (side/ceiling/flat),
	//then the vehicle-clear margin; the last level uses the smallest
	//geometric fit (ceiling at the real top, half-side clearance).
	HullR = VehicleClass.default.CollisionRadius;
	HullH = VehicleClass.default.CollisionHeight;
	VehicleHullSize(VehicleClass, HullR, HullH);

	for(i = 0; i < 3; i++)
	{
		if(i == 0)      { SideF = 1.2; CeilF = 1.5; FlatTol = 150; }
		else if(i == 1) { SideF = 1.0; CeilF = 1.3; FlatTol = 200; }
		else            { SideF = 0.5; CeilF = 1.0; FlatTol = 200; }

		Cand = VehicleSpawnSpot(Location, HullH);
		if(VehicleSpotOK(VehicleClass, Cand, SideF, CeilF, FlatTol, i))
		{
			Spot = Cand;
			return true;
		}

		foreach AllActors(class'PlayerStart', PS)
		{
			if(PS == None)
				continue;
			Cand = VehicleSpawnSpot(PS.Location, HullH);
			if(VehicleSpotOK(VehicleClass, Cand, SideF, CeilF, FlatTol, i))
			{
				Spot = Cand;
				return true;
			}
		}

	}

	//Nothing fits at any relaxation level: the caller keeps the monster on foot.
	Spot = Location;
	return false;
}

//Vehicle spawn centre for a candidate at P: the hull bottom (centre minus
//HullH, CollisionHeight is a half-height) sits 2u above the floor found
//straight below P. Returns P unchanged when there is no floor, so the
//fit checks reject it.
function vector VehicleSpawnSpot(vector P, float HullH)
{
	local vector HitLoc, HitNorm, R;

	if ( Trace(HitLoc, HitNorm, P - vect(0,0,2000), P, false) == None )
		return P;
	R = P;
	R.Z = HitLoc.Z + HullH + 2;
	return R;
}

//Relaxation wrapper: fit the vehicle at the given tolerances, then apply the
//vehicle-clear check (margin 50u strict, 0u at the relaxed levels).
function bool VehicleSpotOK(class<ONSVehicle> VC, vector Spot, float SideF, float CeilF, float FlatTol, int Level)
{
	if(!VehicleFits(VC, Spot, SideF, CeilF, FlatTol))
		return false;
	if(Level == 0)
		return VehicleSpotClear(VC, Spot, 50);
	return VehicleSpotClear(VC, Spot, 0);
}

//v13: true when no OTHER vehicle or vehicle factory occupies the spot -
//spawning on top of a map-placed vehicle (ONS factories respawn vehicles
//at their node) puts two karma bodies in one space, which jitters the
//vehicle at ~700 velocity and kills it in seconds via karma impact damage.
function bool VehicleSpotClear(class<ONSVehicle> VC, vector Loc, float Margin)
{
	local Vehicle V;
	local SVehicleFactory F;
	local float R, H2;

	//v26: distance checks use the REAL hull radius (not the tiny script
	//cylinder - the Leviathan's cylinder is 260 but its hull is 950).
	R = VC.default.CollisionRadius;
	H2 = VC.default.CollisionHeight;
	VehicleHullSize(VC, R, H2);
	foreach AllActors(class'Vehicle', V)
		if ( V != None && !V.bDeleteMe && VSize(V.Location - Loc) < R + V.CollisionRadius + Margin )
			return false;
	foreach AllActors(class'SVehicleFactory', F)
		if ( F != None && !F.bDeleteMe && VSize(F.Location - Loc) < R + 200 )
			return false;
	return true;
}

//v25 REAL HULL SIZES: stock ONS vehicles have TINY script collision
//cylinders (the Leviathan is 260x60!) - the real hull is the karma body,
//which script cannot query (Mesh.Bounds is not exposed in UE2). Probing
//with the cylinder let every "fit" pass while the hull embedded. This
//table returns the generous hull radius/height per vehicle class name.
static function VehicleHullSize(class<Actor> VC, out float R, out float H)
{
	local string N;

	R = VC.default.CollisionRadius;
	H = VC.default.CollisionHeight;
	if ( VC == None )
		return;
	N = string(VC.Name);
	if ( InStr(N, "Leviathan") >= 0 || InStr(N, "MobileAssault") >= 0 )
	{ R = FMax(R, 950); H = FMax(H, 420); }
	else if ( InStr(N, "TC1200") >= 0 || InStr(N, "GenericSD") >= 0 )
	{ R = FMax(R, 600); H = FMax(H, 320); }
	else if ( InStr(N, "HoverTank") >= 0 )   // Goliath + Ion Tank share the chassis
	{ R = FMax(R, 550); H = FMax(H, 280); }
	else if ( InStr(N, "ShockTank") >= 0 )
	{ R = FMax(R, 520); H = FMax(H, 280); }
	else if ( InStr(N, "Artillery") >= 0 )   // SPMA
	{ R = FMax(R, 450); H = FMax(H, 260); }
	else if ( InStr(N, "PRV") >= 0 )          // Hellbender (before "RV")
	{ R = FMax(R, 480); H = FMax(H, 220); }
	else if ( InStr(N, "DualAttackCraft") >= 0 )
	{ R = FMax(R, 450); H = FMax(H, 160); }
	else if ( InStr(N, "AttackCraft") >= 0 )
	{ R = FMax(R, 340); H = FMax(H, 140); }
	else if ( InStr(N, "Bomber") >= 0 )
	{ R = FMax(R, 420); H = FMax(H, 160); }
	else if ( InStr(N, "HoverBike") >= 0 )   // Manta
	{ R = FMax(R, 220); H = FMax(H, 90); }
	else if ( InStr(N, "RV") >= 0 )           // Scorpion
	{ R = FMax(R, 210); H = FMax(H, 90); }
}

//True if a vehicle of this class has clear ceiling + side space at Loc.
//FastTrace is a straight-line block test: rejects ceilings within CeilFactor
//x the vehicle's height and walls within SideFactor x its radius at center
//height. GROUND FOOTPRINT (2026-08-09): the vehicle's bottom must sit on
//solid, FLAT ground - center + 4 cardinal samples at 0.65x radius all hit
//solid ground within H+FlatTol below center with a max FlatTol height
//spread. Without it a vehicle spawns on a ledge/cliff edge and the karma
//body settles tilted or embedded. v24: SideFactor/CeilFactor/FlatTol are
//the 3-level relaxation knobs (strict 1.2/1.5/150 down to 0.85/1.15/400).
function bool VehicleFits(class<ONSVehicle> VC, vector Loc, float SideFactor, float CeilFactor, float FlatTol)
{
	local float H, R;
	local int i;
	local vector Dir, HL, HN;
	local Actor Hit;
	local float GroundZ;

	//v25: real hull size (karma hull table) - NOT the tiny script cylinder.
	VehicleHullSize(VC, R, H);

	//Ceiling: nothing blocking within CeilFactor x half-height above center
	//(1.0 = the vehicle's real top).
	if(!FastTrace(Loc + H * CeilFactor * vect(0,0,1), Loc))
		return false;

	//Sides: nothing blocking at 1.2x radius in 8 directions (4 cardinal +
	//4 diagonal - the diagonal corners of a big vehicle clip walls a
	//cardinal-only check never sees).
	for(i = 0; i < 8; i++)
	{
		if(i == 0) Dir = vect(1,0,0);
		else if(i == 1) Dir = vect(0,1,0);
		else if(i == 2) Dir = vect(-1,0,0);
		else if(i == 3) Dir = vect(0,-1,0);
		else if(i == 4) Dir = vect(1,1,0);
		else if(i == 5) Dir = vect(-1,1,0);
		else if(i == 6) Dir = vect(-1,-1,0);
		else Dir = vect(1,-1,0);
		Dir = Normal(Dir);
		if(!FastTrace(Loc + Dir * R * SideFactor, Loc))
			return false;
	}

	//Ground at center: solid, within H+FlatTol below the vehicle's center.
	//Also reject ground ABOVE the hull bottom (embedded).
	Hit = Trace(HL, HN, Loc - vect(0,0,1000), Loc, false);
	if(Hit == None || HN.Z < 0.5 || (Loc.Z - H - HL.Z) > FlatTol || (HL.Z - (Loc.Z - H)) > 40)
		return false;
	GroundZ = HL.Z;

	//Footprint: 4 cardinal samples at 0.65x radius, solid + flat + not embedded.
	for(i = 0; i < 4; i++)
	{
		if(i == 0) Dir = vect(1,0,0);
		else if(i == 1) Dir = vect(0,1,0);
		else if(i == 2) Dir = vect(-1,0,0);
		else Dir = vect(0,-1,0);
		Hit = Trace(HL, HN, Loc + Dir * R * 0.65 - vect(0,0,1000), Loc + Dir * R * 0.65, false);
		if(Hit == None || HN.Z < 0.5)
			return false;
		if(Abs(HL.Z - GroundZ) > FlatTol || (HL.Z - (Loc.Z - H)) > 40)
			return false;
	}

	return true;
}

//Makes sure a fake PRI exists for the entry calls. Stock Vehicle.KDriverEnter
//reads Controller.PlayerReplicationInfo.HasFlag unconditionally, so entering
//with a None PRI logs "Accessed None 'PlayerReplicationInfo'" and can break
//the entry. Recreates the PRI if it is missing.
function bool EnsureEntryPRI()
{
	if ( MyPRI != None && !MyPRI.bDeleteMe )
		return true;

	MyPRI = Spawn(class'VehicleMonsterPRI');
	if ( MyPRI == None )
		return false;

	MyPRI.Team = Spawn(class'TeamInfo');
	if ( MyPRI.Team != None )
	{
		MyPRI.Team.TeamIndex = 1;
		MyPRI.Team.RemoteRole = ROLE_None;
		MyPRI.Team.bAlwaysRelevant = False;
	}
	return true;
}

//Clean up the fake PRI + TeamInfo so nothing leaks when the monster dies.
simulated event Destroyed()
{
	if ( Role == ROLE_Authority )
	{
		if ( MyPRI != None )
		{
			if ( MyPRI.Team != None )
				MyPRI.Team.Destroy();
			MyPRI.Destroy();
			MyPRI = None;
		}
	}
	Super.Destroyed();
}

//=====================================================================
// Seat filling: spawn one VehicleMonsterGunner per passenger weapon seat
// (turret seats) and drive it into the seat via the stock TryToDrive path.
// The gunner pawn is ghosted like the driver, and its Controller is NOT
// re-linked after entry (KDriverEnter's UnPossess clears Pawn.Controller),
// so InvasionPro's NumHostileMonsters() never counts it - it is a seat
// occupant, not a wave monster. Players can't enter an occupied seat.
//=====================================================================
function FillSeats()
{
	local int i;
	local ONSWeaponPawn W;
	local VehicleMonsterGunner G;
	local Controller GC;
	local bool bAnyEmpty;

	//Only fill seats when the monster driver is actually inside - a
	//driverless parked vehicle shouldn't get gunners (and the retry pass
	//must not fill seats of a vehicle the driver failed to enter).
	if(MyVehicle == None || MyVehicle.bDeleteMe || MyVehicle.Driver == None)
		return;

	//Seat entry reads the entry PRI (see EnsureEntryPRI); without one the
	//gunner's KDriverEnter would hit a None PRI.
	if(!EnsureEntryPRI())
		return;

	for(i = 0; i < MyVehicle.WeaponPawns.Length; i++)
	{
		W = MyVehicle.WeaponPawns[i];
		if(W == None || W.Driver != None)
		{
			if(W == None)
				bAnyEmpty = true;
			continue;
		}
		bAnyEmpty = true;

		//Spawn the gunner. Try in order: (1) above the vehicle roof (proven
		//on open maps), (2) AT THE SEAT'S OWN POSITION + its height - the
		//WeaponPawn is attached at the weapon bone, so this is exactly where
		//the monster should sit and works when the vehicle parks UNDER
		//COVER (Leviathan under a ceiling on ONS-Primeval made the roof
		//spawn fail forever: "gunner SPAWN FAILED" loops), (3) higher above
		//the roof, (4) the vehicle center as last resort. The gunner is
		//ghosted, so any clear spot works - it just needs to exist to drive
		//into the seat.
		G = Spawn(class'VehicleMonsterGunner', None,, MyVehicle.Location + (MyVehicle.CollisionHeight + 120) * vect(0,0,1));
		if ( G == None )
			G = Spawn(class'VehicleMonsterGunner', None,, W.Location + (W.CollisionHeight + 60) * vect(0,0,1));
		if ( G == None )
			G = Spawn(class'VehicleMonsterGunner', None,, MyVehicle.Location + (MyVehicle.CollisionHeight + 300) * vect(0,0,1));
		if ( G == None )
			G = Spawn(class'VehicleMonsterGunner', None,, MyVehicle.Location);
		if(G == None)
			continue;

		//Ghost the gunner before entry (same as the driver).
		//NOTE: the gunner stays VISIBLE + client-simulated (2026-08-08
		//user request - they want to SEE the monsters in the seats). The
		//"falling out" problem is fixed by the no-eject seat subclasses
		//(VehicleMonsterSeat*) refusing KDriverLeave, NOT by hiding the
		//gunner pawn.
		G.SetCollision(false, false, false);
		G.bCollideWorld = false;
		G.SetPhysics(PHYS_None);

		//The seat pawn must not be team-locked. ONSWeaponPawn.TryToDrive
		//hands any pawn whose team differs from the seat's Team to the
		//main vehicle's TryToDrive, which refuses while a monster drives
		//it. So the seat takes the gunner's team for the entry check.
		W.bTeamLocked = false;
		//bNonHumanControl sticks TRUE forever once any bot has sat in the
		//seat (bots CAN enter the team-255 unlocked seat) - stock
		//Vehicle.TryToDrive then refuses our gunner forever (IonTank turret
		//"gunner could NOT enter" loops). Clear it before entry; our
		//KDriverEnter re-sets it via Super (harmless for a monster).
		W.bNonHumanControl = false;

		//Mid-game spawns get no controller (Pawn.PostBeginPlay only adds
		//one at level startup), and the seat's TryToDrive needs one. The
		//controller moves onto the seat on entry, as the driver's does.
		GC = G.Controller;
		if(GC == None && G.ControllerClass != None)
		{
			GC = Spawn(G.ControllerClass);
			if(GC != None)
				GC.Possess(G);
		}
		if(GC != None)
		{
			GC.bIsPlayer = true;   // TryToDrive gate (same trick as the driver)
			GC.PlayerReplicationInfo = MyPRI;   // transient - detached below
		}
		W.Team = G.GetTeamNum();
		if(W.TryToDrive(G))
		{
			//Blue team on the seat so its turret renders (SetTeamNum triggers
			//TeamChanged -> Gun.SetTeam(1) -> blue skin replicates via RepSkin).
			W.SetTeamNum(1);
			//Point the seat weapon at the MAIN driver monster so projectiles
			//report a Monster as Instigator (InvasionPro scaling + credit).
			if(W.Gun != None)
				W.Gun.Instigator = MyVehicle.Driver;
		}
		else
		{
			if(bDebugSeatLog && SeatFillTries < 12)
				Log("VehicleMonster SEAT REJECT: "$W$" vehicle="$MyVehicle$" needsFlip="$(W.VehicleBase != None && W.VehicleBase.NeedsFlip())$" seatTeam="$W.Team$" gunnerTeam="$G.GetTeamNum()$" seatDriver="$W.Driver$" seatHealth="$W.Health$" bNonHuman="$W.bNonHumanControl$" gunnerCtrl="$GC, 'VehicleMonster');
			if(GC != None)
				GC.Destroy();
			G.Destroy();
		}
		if(GC != None)
		{
			GC.PlayerReplicationInfo = None;
			GC.bIsPlayer = false;
		}
	}

	//RETRY UNTIL FILLED (2026-08-08): a seat can reject entry while the
	//karma vehicle is still settling (NeedsFlip etc) and the roof spawn can
	//fail while the vehicle is moving. Keep retrying every 1.5s until every
	//seat is filled or we've tried 12 times (~18s) - after that the vehicle
	//likely died or the seat is genuinely unusable (FillSeats returns early
	//on a destroyed/driverless vehicle, which also stops the chain).
	if(bAnyEmpty && SeatFillTries < 12)
	{
		SeatFillTries++;
		SetTimer(1.5, false);
	}
}


//Escape safety net: a driver that was seated and is now on foot left its
//vehicle by a path that skipped KDriverLeave. Kill it through Died so
//Invasion's monster count (and the wave) is updated.
function Tick(float DT)
{
	local Controller C;

	Super.Tick(DT);

	if ( Role != ROLE_Authority || bDeleteMe )
		return;

	if ( DrivenVehicle != None )
	{
		bWasDriving = true;
		return;
	}
	if ( bWasDriving && Health > 0 )
	{
		C = Controller;
		Health = 0;
		Died(C, class'DamageType', Location);
	}
}

//Kills all seat gunners silently when the vehicle dies (called from the
//shells' Died before Super.Died). Gunners are NOT scored - the main driver
//monster's death carries the kill credit - so they're just destroyed.
function KillGunners(ONSVehicle V, Controller Killer)
{
	local int i;
	local ONSWeaponPawn W;
	local Controller GC;

	if(V == None)
		return;

	for(i = 0; i < V.WeaponPawns.Length; i++)
	{
		W = V.WeaponPawns[i];
		if(W == None || W.Driver == None)
			continue;
		GC = W.Controller;
		if(GC != None)
		{
			GC.Pawn = None;
			GC.Destroy();
		}
		W.Driver.Destroy();
		W.Driver = None;
		W.Controller = None;
	}
}

//Random player look for this driver, drawn from the human mesh families
//(HumanMaleA / HumanFemaleA) in the player lists. Jakob stays the fallback.
function ChooseDriverSkin()
{
	local array<xUtil.PlayerRecord> Recs;
	local array<int> Pool;
	local xUtil.PlayerRecord Rec;
	local int i;

	class'xUtil'.static.GetPlayerList(Recs);
	for (i = 0; i < Recs.Length; i++)
	{
		if (Left(Recs[i].MeshName, 11) ~= "HumanMaleA." || Left(Recs[i].MeshName, 13) ~= "HumanFemaleA.")
		{
			Pool.Length = Pool.Length + 1;
			Pool[Pool.Length - 1] = i;
		}
	}
	if (Pool.Length == 0)
		return;

	Rec = Recs[Pool[Rand(Pool.Length)]];
	DriverMeshName = Rec.MeshName;
	DriverBodySkinName = Rec.BodySkinName;
	DriverFaceSkinName = Rec.FaceSkinName;
	ApplyDriverSkin();
}

//Runs on the server and on every client. Loads the chosen look by name, so
//the client never depends on a replicated object reference.
simulated function ApplyDriverSkin()
{
	if (DriverMeshName == "")
		return;
	if (DriverMesh == None)
		DriverMesh = Mesh(DynamicLoadObject(DriverMeshName, class'Mesh', true));
	if (DriverMesh == None)
		return;
	if (DriverBodySkin == None && DriverBodySkinName != "")
		DriverBodySkin = Material(DynamicLoadObject(DriverBodySkinName, class'Material', true));
	if (DriverFaceSkin == None && DriverFaceSkinName != "")
		DriverFaceSkin = Material(DynamicLoadObject(DriverFaceSkinName, class'Material', true));
	if (Mesh != DriverMesh)
	{
		LinkMesh(DriverMesh);
		AssignInitialPose();
		ResumeSeatedAnim();
	}
	if (DriverBodySkin != None)
		Skins[0] = DriverBodySkin;
	if (DriverFaceSkin != None)
		Skins[1] = DriverFaceSkin;
}

//LinkMesh resets the animation state, so a relink while seated must loop
//the seated pose again (mirrors Pawn.StartDriving).
simulated function ResumeSeatedAnim()
{
	local name SeatAnim;

	if (DrivenVehicle == None || !DrivenVehicle.bDrawDriverInTP)
		return;
	SeatAnim = DrivenVehicle.DriveAnim;
	if (!HasAnim(SeatAnim))
		SeatAnim = 'Vehicle_Driving';
	if (HasAnim(SeatAnim))
	{
		bPhysicsAnimUpdate = false;
		bWaitForAnim = false;
		LoopAnim(SeatAnim);
		SetAnimFrame(0.5);
	}
}

//Replaces xPawn.PostNetReceive, which would Setup() the Jakob default.
simulated event PostNetReceive()
{
	ApplyDriverSkin();
}

//Names may arrive after PostNetBeginPlay; PostNetReceive covers that case.
simulated function PostNetBeginPlay()
{
	Super.PostNetBeginPlay();
	ApplyDriverSkin();
}

defaultproperties
{
	MonsterName="Vehicle Monster"
	//Explicit health so the driver pawn is never fragile regardless of how
	//the monster is spawned (InvasionPro's MonsterTable NewHealth also
	//applies on top of this when the table matches).
	Health=100
	HealthMax=100
	//Bump the default so kills are worth something in Invasion
	ScoringValue=10
	//Use our driving-aware MonsterController subclass (stock Monster defaults
	//to SkaarjPack.MonsterController, which hard-casts Monster(Pawn) and
	//breaks when the controller is transferred to a vehicle).
	ControllerClass=Class'VehicleMonsterController'
}
