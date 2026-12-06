//=============================================================================
// VehicleMonsterController
//
// The AI brain for VehicleMonster. Extends SkaarjPack.MonsterController.
// When the monster is DRIVING (KDriverEnter transferred the controller to
// the vehicle, so Controller.Pawn IS the vehicle), the stock MonsterController
// state machine must NOT run - it hard-casts Monster(Pawn) everywhere and
// would spam "Accessed None" (Pawn is a vehicle, not a Monster). Instead
// we redirect into the custom 'Driving' state below, which moves the
// vehicle via Throttle/Steering and fires via the vehicle's own weapons.
// Every stock state-dispatch function is guarded: driving -> Driving;
// on foot -> stock monster behavior.
//
// NOTE: bIsPlayer=false (no PRI, no scoreboard entries). A fake PRI
// (VehicleMonsterPRI) is attached transiently during TryToDrive.
//=============================================================================
class VehicleMonsterController extends MonsterController;

var float FireRange;        // max distance to fire vehicle weapons
var float RefireTime;       // seconds between vehicle shots
var float NextFireTime;     // next tick time a vehicle shot is allowed
var NavigationPoint RoamDest; // random destination while driving with no enemy
var float LastRescueTime;   // cooldown between void rescues
var vector RescueSpot;      // cached rescue destination (stable target)
var bool bRescueSpotValid;  // RescueSpot has been picked
//2026-08-09 v24: the void-rescue threshold is map-adaptive. The old fixed
//Z < -5000 fired CONSTANTLY on low-Z ONS maps (ONS-Torlan plays at
//Z -5000..-8000) - every vehicle got teleport-slammed in a loop and
//exploded. VoidFloor() = lowest NavigationPoint Z on the map minus 2500.
var bool bVoidFloorCached;
var float VoidFloorZ;
//Route-following: the native pathfinder fills RouteCache with nodes; we
//drive toward RouteCache[RouteIndex] and advance as the vehicle reaches
//each one. This stops tanks/hovercraft from ramming walls when the target
//isn't in a straight line.
var int RouteIndex;         // current node in RouteCache
var Actor RouteDest;        // final destination the route leads to
var float LastRouteTime;    // last time we recomputed the route
var bool bRouteValid;       // RouteCache holds a usable path
//2026-08-09 manual-network routing: DM-style maps have NO RoadPathNode/
//HoverPathNode/FlyingPathNode, and native FindPathTo (walking-pawn
//oriented) returns nothing useful for ground vehicles there. When the map
//lacks vehicle pathnodes we hand-walk the base PathNode network instead.
var bool bVehicleNodesCached;  // MapHasVehiclePathNodes computed (nav net is static)
var bool bHasVehiclePathNodes; // map has Road/Hover/FlyingPathNode
var float RoamTimer;        // time the current roam dest was picked
var float LastRoamMove;     // last time the vehicle moved while roaming
var float WaterTime;         // seconds a wheeled craft has been submerged
var config bool bDebugLeviathanLog; // log Leviathan height above ground every 3s
var config bool bDebugRouteLog;     // log each route recompute and the node classes it uses
var float LastLeviLog;
var float DeployStartTime;      // Level time the Leviathan entered Deploying (0 = not deploying)
var float DeployWatchdogSecs;   // stock deploy takes ~6.3s; past this it is stuck
//v18 xBot-inspired driving: bots' native MoveToward RAMPS throttle/steering
//toward their targets instead of snapping them - raw per-tick snaps are what
//made our manual driving look jerky/robotic next to xbots.
var float SmoothThrottle;    // v18: smoothed throttle state
var float SmoothSteering;    // v18: smoothed steering state
//v27 NATIVE-DRIVE EXPERIMENT (ForMonsterContr): start every vehicle in
//native MoveToward mode (stock-bot style) and only fall back to our manual
//Throttle/Steering feeding if the vehicle CREPS (native AI can under-drive
//karma vehicles for non-PlayerController drivers).
var bool bNativeDrive;       // true: MoveToward drives (called from Driving state)
var float NativeDriveStart;  // when the current native-drive window began
var float NativeMaxSpeed;    // peak speed during the window
//v26 ForMonsterContr anti-camp jitter (stale-target wiggle): the reference
//controller never camps - if the steering target is unchanged for >3s
//without movement, aim at a jittered point nearby for 2s, then resume.
var float LastDestChange;    // last time the steering target changed
var vector LastDestLoc;      // last steering target location
var bool bJittering;         // currently steering at a jitter point
var float JitterTime;        // when jittering started
var vector JitterPoint;      // jitter steering target

//True when this controller's Pawn is the monster's vehicle (driving) or a
//passenger weapon seat (turret seat - ONSWeaponPawn extends Vehicle, NOT
//ONSVehicle, so both must be checked).
simulated function bool IsDriving()
{
	return (Pawn != None
		&& (ONSVehicle(Pawn) != None || ONSWeaponPawn(Pawn) != None));
}

//Picks a rescue destination for the void rescue. InvasionPro's
//FindPlayerStart rotates its selection on every call (OldNode-based
//rating), so we call it repeatedly and keep the first start that is NOT
//underwater - a vehicle dumped into the ocean would just sink again.
function NavigationPoint FindRescueSpot()
{
	local NavigationPoint N, Last;
	local int i;

	for(i = 0; i < 8; i++)
	{
		N = Level.Game.FindPlayerStart(Self, 0);
		if(N == None)
			break;
		Last = N;
		if(N.PhysicsVolume == None || !N.PhysicsVolume.bWaterVolume)
			return N;
	}
	return Last;
}

//Map-adaptive void floor (2026-08-09 v24): 2500u below the map's LOWEST
//navigation point. Vehicles can never legitimately drive below the lowest
//nav point by more than a couple hundred u (nav points sit on terrain), so
//anything past that is a true fall out of the world - on ANY map. The old
//fixed -5000 fired on low-Z ONS maps (Torlan plays at -5000..-8000) and
//teleport-slammed every vehicle in a loop. Initialized at -2500 so normal
//maps behave like before (floor -5000) while low-Z maps adapt downward.
function float VoidFloor()
{
	local NavigationPoint N;

	if ( bVoidFloorCached )
		return VoidFloorZ;
	bVoidFloorCached = true;
	VoidFloorZ = -2500.0;
	for ( N = Level.NavigationPointList; N != None; N = N.NextNavigationPoint )
		if ( N.Location.Z < VoidFloorZ )
			VoidFloorZ = N.Location.Z;
	VoidFloorZ -= 2500.0;
	return VoidFloorZ;
}

//2026-08-09: true when the map has any RoadPathNode/HoverPathNode/
//FlyingPathNode (ONS-style maps with dedicated vehicle nav networks).
//Cached - the navigation network is static per map.
function bool MapHasVehiclePathNodes()
{
	local NavigationPoint N;

	if ( bVehicleNodesCached )
		return bHasVehiclePathNodes;
	bVehicleNodesCached = true;
	for ( N = Level.NavigationPointList; N != None; N = N.NextNavigationPoint )
		if ( N.IsA('RoadPathNode') || N.IsA('HoverPathNode') || N.IsA('FlyingPathNode') )
		{
			bHasVehiclePathNodes = true;
			break;
		}
	return bHasVehiclePathNodes;
}

//Vehicle-fit check at a nav point (2026-08-09): ceiling 1.5x the shell's
//height + 4 cardinal side traces at 1.2x its radius - same idea as
//InvasionProMod.VehicleFits, but sized to the SHELL we're driving (Pawn
//IS the vehicle here). Big craft (Leviathan) reject nodes they'd embed in.
function bool NodeVehicleClear(vector Spot)
{
	local int i;
	local vector Dir;

	if ( Pawn == None )
		return false;
	if ( !FastTrace(Spot + Pawn.CollisionHeight * 1.5 * vect(0,0,1), Spot) )
		return false;
	for ( i = 0; i < 4; i++ )
	{
		if ( i == 0 ) Dir = vect(1,0,0);
		else if ( i == 1 ) Dir = vect(0,1,0);
		else if ( i == 2 ) Dir = vect(-1,0,0);
		else Dir = vect(0,-1,0);
		if ( !FastTrace(Spot + Dir * (Pawn.CollisionRadius * 1.2), Spot) )
			return false;
	}
	return true;
}

//2026-08-09: hand-walks the base NavigationPoint network from the nearest
//node toward Dest, greedily chaining reachable nodes (must PROGRESS toward
//the destination - prevents loops). Pass 1 prefers plain base PathNodes
//(the DM network), pass 2 accepts any NavigationPoint (sparse maps).
//GROUND VEHICLES (bFlying=false) additionally require non-water nodes,
//solid ground below and vehicle clearance (NodeVehicleClear). FLYING
//CRAFT (bFlying=true, 2026-08-09 v23) skip those geometry checks - they
//fly over water/cliffs/gaps, so only the node chain matters. With
//bFillRoute the chain is written into RouteCache so the normal Tick
//route-following drives it strictly node-to-node. Returns true when at
//least one hop exists.
function bool ManualRouteWalk(vector Dest, optional bool bFillRoute, optional bool bFlying)
{
	local NavigationPoint Cur, N, Best, Seed;
	local float BestD, NodeDist, SeedD;
	local vector HL, HN;
	local Actor Hit;
	local int i, Pass, idx;

	if ( Pawn == None )
		return false;

	//Seed: nearest NavigationPoint to the vehicle (water nodes allowed for
	//flying craft - they don't sink).
	Seed = None;
	SeedD = 100000000.0;
	for ( N = Level.NavigationPointList; N != None; N = N.NextNavigationPoint )
	{
		if ( !bFlying && N.PhysicsVolume != None && N.PhysicsVolume.bWaterVolume )
			continue;
		NodeDist = VSize(N.Location - Pawn.Location);
		if ( NodeDist < SeedD )
		{
			SeedD = NodeDist;
			Seed = N;
		}
	}
	if ( Seed == None )
		return false;

	if ( bFillRoute )
		for ( i = 0; i < 16; i++ )
			RouteCache[i] = None;
	idx = 0;
	Cur = Seed;
	for ( i = 0; i < 16; i++ )
	{
		//Close enough to the destination - drive straight the rest.
		if ( VSize(Dest - Cur.Location) < 1000 )
			break;

		//Pass 1 prefers plain PathNodes; pass 2 any NavigationPoint.
		Best = None;
		for ( Pass = 0; Pass < 2 && Best == None; Pass++ )
		{
			BestD = 100000000.0;
			for ( N = Level.NavigationPointList; N != None; N = N.NextNavigationPoint )
			{
				if ( N == None || N == Cur )
					continue;
				if ( Pass == 0 && !N.IsA('PathNode') )
					continue;
				NodeDist = VSize(N.Location - Cur.Location);
				if ( NodeDist < 250 || NodeDist > 2000 )
					continue;
				//Must make progress toward the destination (loop guard).
				if ( VSize(N.Location - Dest) >= VSize(Cur.Location - Dest) - 50 )
					continue;
				if ( !bFlying )
				{
					if ( N.PhysicsVolume != None && N.PhysicsVolume.bWaterVolume )
						continue;
					//Solid ground under the node (no cliff drops).
					Hit = Trace(HL, HN, N.Location - vect(0,0,900), N.Location, false);
					if ( Hit == None || HN.Z < 0.5 )
						continue;
					//Vehicle must fit at the node (ceiling + sides).
					if ( !NodeVehicleClear(N.Location) )
						continue;
				}
				if ( NodeDist < BestD )
				{
					BestD = NodeDist;
					Best = N;
				}
			}
		}
		if ( Best == None )
			break;   // dead end - keep whatever chain we have

		if ( bFillRoute )
			RouteCache[idx] = Best;
		idx++;
		Cur = Best;
	}

	if ( bFillRoute && idx > 0 )
	{
		RouteIndex = 0;
		//Skip nodes we're already standing on (same as the native branch).
		while ( RouteIndex < 15 && RouteCache[RouteIndex] != None
			&& VSize(RouteCache[RouteIndex].Location - Pawn.Location) < 250 )
			RouteIndex++;
	}
	return ( idx > 0 );
}

//Reachability check for roam candidates (2026-08-09): native FindPathTo
//returns None for ground vehicles on maps without vehicle pathnodes, which
//starved PickRoamDest into its last-resort (unreachable) branch. Uses the
//same manual network walk the route follower uses.
function bool RouteReachable(vector Dest)
{
	if ( Pawn != None && MapHasVehiclePathNodes() )
		return ( FindPathTo(Dest) != None );
	return ManualRouteWalk(Dest, false, (Pawn != None && Pawn.bCanFly));
}

//v18 WALL AVOIDANCE (xBot skill): stock bots' native MoveToward slides
//vehicles along walls; ours rammed them and sat there. If a real wall
//(HitNormal.Z < 0.7 - slopes excluded) blocks the path ahead, steer toward
//the side with more clearance. Returns true when a wall forces steering.
function bool AvoidWall(Vehicle V, float Speed, out float SteerHint)
{
	local vector Fwd, SideDir, HL, HN;
	local float LookDist;
	local Actor Hit;

	if ( V == None )
		return false;

	Fwd = vector(V.Rotation);
	Fwd.Z = 0;
	Fwd = Normal(Fwd);
	LookDist = 250.0 + 0.35 * Speed;

	Hit = Trace(HL, HN, V.Location + Fwd * LookDist, V.Location + vect(0,0,120), false);
	if ( Hit == None || HN.Z >= 0.7 )
		return false;   // clear, or just a slope (not a wall)

	//Blocked by a real wall - steer to the side with more clearance.
	SideDir = Normal(Fwd Cross vect(0,0,1));
	if ( FastTrace(V.Location + (Fwd + SideDir) * LookDist * 0.8, V.Location + vect(0,0,120)) )
		SteerHint = 1.0;
	else if ( FastTrace(V.Location + (Fwd - SideDir) * LookDist * 0.8, V.Location + vect(0,0,120)) )
		SteerHint = -1.0;
	else
		SteerHint = 0.0;
	return ( SteerHint != 0.0 );
}

//Drives the vehicle directly. The stock native AI (MoveToward/MoveTo) only
//creeps karma vehicles, so we feed Throttle/Steering/Rise ourselves every
//tick - the same input vars the engine uses for player drivers. Passenger
//seat pawns (ONSWeaponPawn) are stationary - no movement input, just aim
//and fire (handled by the Driving state's FireWeaponAt).
function Tick(float DeltaTime)
{
	local Vehicle V;
	local vector Dir, X, Y, Z, Side;
	local float Fwd, Str;
	local float LookDist, ThrottleTarget, SteeringTarget, AltErr, Speed;
	local Actor Dest;
	local vector SteerTarget;
	local NavigationPoint N;
	local Actor FloorHit;
	local vector FloorHL, FloorHN;
	local float GroundZ;
	local ONSMobileAssaultStation Station;

	Super.Tick(DeltaTime);

	if ( !IsDriving() )
		return;

	V = Vehicle(Pawn);
	Speed = VSize(V.Velocity);

	if ( bDebugLeviathanLog && V.IsA('ONSMobileAssaultStation') && Level.TimeSeconds - LastLeviLog > 3.0 )
	{
		LastLeviLog = Level.TimeSeconds;
		GroundZ = V.Location.Z - 99999;
		FloorHit = Trace(FloorHL, FloorHN, V.Location - vect(0,0,5000), V.Location, false);
		if ( FloorHit != None )
			GroundZ = FloorHL.Z;
		Log("LEVIATHAN_ALT z="$V.Location.Z$" groundZ="$GroundZ$" gap="$(V.Location.Z - GroundZ)$" speed="$Speed$" phys="$V.Physics$" state="$V.GetStateName()$" driver="$V.Driver);
	}

	//TEST PARKED MODE: the test mutator parks the 6 wheeled monsters in a
	//row so they can be inspected side by side. Idle the vehicle - zero
	//inputs, no firing - but keep it alive and rendered. The Driving state
	//also clears MoveTarget/Enemy so the native AI has nothing to chase.
	if ( V.Driver != None && VehicleMonster(V.Driver) != None
		&& VehicleMonster(V.Driver).bTestParked )
	{
		V.Throttle = 0;
		V.Steering = 0;
		V.Rise = 0;
		MoveTarget = None;
		StopFiring();
		return;
	}

	//Never fire without line of sight: if the enemy went behind cover,
	//stop the weapons (otherwise turrets keep blasting through walls).
	//Applies to the main vehicle AND passenger seats.
	if ( Enemy != None && Enemy.Health > 0 && !LineOfSightTo(Enemy) )
		StopFiring();

	//Passenger seat (turret): stationary - nothing to move. The main
	//vehicle's controller handles movement and void rescue.
	if ( ONSWeaponPawn(Pawn) != None )
		return;

	//DEPLOY WATCHDOG: the stock Deploying state finishes through latent
	//sleep() calls, and on the Leviathan it never gets past Deploying. After
	//DeployWatchdogSecs, finish the deploy with the same steps the stock
	//Deploying state ends with.
	Station = ONSMobileAssaultStation(Pawn);
	if ( Station != None && Station.IsInState('Deploying') )
	{
		if ( DeployStartTime == 0 )
			DeployStartTime = Level.TimeSeconds;
		else if ( Level.TimeSeconds - DeployStartTime > DeployWatchdogSecs )
		{
			if ( bDebugLeviathanLog )
				Log("LEVIATHAN_DEPLOY_WATCHDOG forcing Deployed");
			DeployStartTime = 0;
			Station.bMovable = False;
			Station.bStationary = True;
			Station.SetPhysics(PHYS_None);
			Station.ServerPhysics = PHYS_None;
			if ( Station.Weapons.Length > 1 && Station.Weapons[1] != None )
				Station.Weapons[1].bForceCenterAim = False;
			Station.SetActiveWeapon(1);
			Station.bWeaponisFiring = false;
			Station.TPCamLookat = Station.DeployedTPCamLookat;
			Station.TPCamWorldOffset = Station.DeployedTPCamWorldOffset;
			Station.FPCamPos = Station.DeployedFPCamPos;
			Station.bEnableProximityViewShake = False;
			Station.bDeployed = True;
			Station.GotoState('Deployed');
		}
	}
	else
		DeployStartTime = 0;

	//ANCHORED LEVIATHAN (ForMonsterContr pattern): while the Mobile
	//Assault Station is deploying/deployed/undeploying it is pinned
	//(PHYS_None, bMovable=false) - movement inputs do nothing while
	//pinned. Zero them and wait; the Driving state handles
	//deploy/undeploy decisions.
	if ( Pawn.IsA('ONSMobileAssaultStation')
		&& (Pawn.IsInState('Deploying') || Pawn.IsInState('Deployed') || Pawn.IsInState('UnDeploying')) )
	{
		V.Throttle = 0;
		V.Steering = 0;
		V.Rise = 0;
		return;
	}

	//Force replication: FAST VEHICLES on busy servers (2026-08-08 v16).
	//WHEELED craft (ONSWheeledCraft) driven by a non-player controller
	//stop sending position updates - the client keeps the spawn position
	//and the monster drives around INVISIBLE. HOVER + FLYING craft
	//(Manta/Cicada/DualCicada) replicate natively BUT the net driver
	//THROTTLES their updates when bandwidth is saturated (32-bot server)
	//- they move 1000+ u/s, so each late update is a huge position snap =
	//the periodic WARPING the tester saw (wheeled/tread are slow or
	//force-replicated, so they stayed smooth). Forcing NetUpdateTime
	//behind the current time makes the net driver include this actor in
	//EVERY replication pass, so Location/Velocity/karma state goes out
	//every tick.
	if ( V.IsA('ONSWheeledCraft') || V.IsA('ONSHoverCraft') || Pawn.bCanFly )
		V.NetUpdateTime = Level.TimeSeconds - 1;

	//Void rescue: teleport the vehicle back to a safe spot if it fell out
	//of the world. THREE critical fixes vs the original implementation:
	// * Threshold: Z < -250 was far too high. On island maps (DM-DesertIsle
	//   etc.) the ocean floor is below it, so any vehicle that drove into
	//   the sea triggered the rescue CONSTANTLY.
	// * ADAPTIVE FLOOR (v24): the fixed Z < -5000 was far too LOW on
	//   low-Z ONS maps - ONS-Torlan plays at Z -5000..-8000, so EVERY
	//   vehicle tripped the rescue, got SetLocation-slammed every 2s and
	//   exploded ("spontaneously destroyed" / driver killed). VoidFloor()
	//   = lowest nav point Z - 2500: vehicles can never legitimately sit
	//   that far below the nav network, on ANY map. ("In space" zone
	//   check removed - some ONS maps' playable zones are named that, and
	//   a real fall always drops below the floor anyway.)
	// * Rate limit + cached target: InvasionPro's FindPlayerStart rotates
	//   its selection on EVERY call (OldNode-based rating), so calling it
	//   every tick teleported the vehicle to a DIFFERENT map position
	//   every tick. We pick ONE spot per fall and stick to it.
	if ( V.Location.Z < VoidFloor() )
	{
		if ( Level.TimeSeconds - LastRescueTime > 2.0 )
		{
			LastRescueTime = Level.TimeSeconds;
			if ( !bRescueSpotValid )
			{
				N = FindRescueSpot();
				if ( N != None )
				{
					RescueSpot = N.Location + vect(0,0,200);
					bRescueSpotValid = true;
				}
			}
			if ( bRescueSpotValid )
			{
				V.SetLocation(RescueSpot);
				V.Velocity = vect(0,0,0);
				V.Throttle = 0;
				V.Steering = 0;
				V.Rise = 0;
				RoamDest = None;
				//Move the ghosted driver pawn along too, so the monster
				//doesn't pop back at its old spawn spot when the vehicle
				//eventually dies.
				if ( V.Driver != None && VehicleMonster(V.Driver) != None )
					VehicleMonster(V.Driver).SetLocation(RescueSpot);
			}
		}
		return;
	}
	bRescueSpotValid = false;

	//DEEP-WATER RESCUE (wheeled craft): hover/flying vehicles climb out of
	//water via the Rise input, but ONSWheeledCraft just sink to the bottom
	//and can never drive back up the slope (DM-DesertIsle ocean floor etc.).
	//If a wheeled craft has been genuinely submerged for >5s (deep - below
	//Z=-200 - and not actively driving out), teleport it to the cached land
	//rescue spot, same as the void rescue. Shallow fords are fine - the
	//vehicle drives through them before the 5s timer matters.
	if ( V.IsA('ONSWheeledCraft')
		&& V.PhysicsVolume != None && V.PhysicsVolume.bWaterVolume )
	{
		WaterTime += DeltaTime;
		if ( WaterTime > 5.0 && V.Location.Z < -200 && VSize(V.Velocity) < 150 )
		{
			if ( Level.TimeSeconds - LastRescueTime > 2.0 )
			{
				LastRescueTime = Level.TimeSeconds;
				if ( !bRescueSpotValid )
				{
					N = FindRescueSpot();
					if ( N != None )
					{
						RescueSpot = N.Location + vect(0,0,200);
						bRescueSpotValid = true;
					}
				}
				if ( bRescueSpotValid )
				{
					V.SetLocation(RescueSpot);
					V.Velocity = vect(0,0,0);
					V.Throttle = 0;
					V.Steering = 0;
					V.Rise = 0;
					RoamDest = None;
					if ( V.Driver != None && VehicleMonster(V.Driver) != None )
						VehicleMonster(V.Driver).SetLocation(RescueSpot);
				}
			}
			return;
		}
	}
	else
		WaterTime = 0.0;

	//v27 NATIVE-DRIVE EXPERIMENT: when bNativeDrive, the Driving state's
	//MoveToward drives the vehicle (stock-bot style) - keep our hands off
	//Throttle/Steering here so they don't fight the native AI.
	//CREEP DETECTOR: if the vehicle never exceeds 150 u/s over a 2.5s
	//window, native MoveToward is under-driving (our MonsterController-
	//derived driver doesn't get the full bot throttle path) - flip to the
	//proven manual feeding and log it.
	if ( bNativeDrive )
	{
		if ( Speed > NativeMaxSpeed )
			NativeMaxSpeed = Speed;
		if ( Level.TimeSeconds - NativeDriveStart > 2.5 )
		{
			if ( NativeMaxSpeed < 150 )
			{
				bNativeDrive = false;
				SmoothThrottle = 0.0;
				SmoothSteering = 0.0;
			}
			else
			{
				//Native is moving it fine - re-arm the window.
				NativeDriveStart = Level.TimeSeconds;
				NativeMaxSpeed = Speed;
			}
		}
		return;
	}

	if ( MoveTarget != None )
		Dest = MoveTarget;
	else
		Dest = Enemy;
	if ( Dest == None )
		Dest = RoamDest;
	if ( Dest == None )
		return;

	//Route following: while a path is cached, steer toward the CURRENT
	//route node instead of the final destination - the vehicle snakes
	//around corners instead of ramming walls. SPEED-ADAPTIVE LOOKAHEAD
	//(v18, xBot skill): bots' native MoveToward aims at a lead point that
	//grows with speed - a fixed 450u advance made fast craft turn late and
	//snake. At 1000 u/s we lead 900u; at 100 u/s only 350u.
	LookDist = FClamp(Speed * 0.35, 350.0, 900.0);
	if ( bRouteValid && RouteCache[RouteIndex] != None )
	{
		Dest = RouteCache[RouteIndex];
		if ( VSize(Dest.Location - V.Location) < LookDist )
		{
			RouteIndex++;
			if ( RouteIndex >= 16 || RouteCache[RouteIndex] == None )
				bRouteValid = false;   // route exhausted - recompute in state
			else
				Dest = RouteCache[RouteIndex];   // lookahead: next node
		}
	}

	//ForMonsterContr STALE-TARGET JITTER (v26): the reference controller
	//never camps - if we've been steering at the same target for >3s
	//without moving (wall-hugged, wedged on a node, or parked at max
	//range), aim at a jittered point nearby for 2s, then resume. This is
	//the anti-camp "MoveTo(Pawn.Location+VRand()*600)" behavior from
	//FortInv's ForMonsterContr, adapted to our manual Throttle/Steering.
	SteerTarget = Dest.Location;
	if ( VSize(Dest.Location - LastDestLoc) > 200 )
	{
		LastDestLoc = Dest.Location;
		LastDestChange = Level.TimeSeconds;
	}
	else if ( !bJittering && Level.TimeSeconds - LastDestChange > 3.0
		&& VSize(V.Velocity) < 150 )
	{
		bJittering = true;
		JitterTime = Level.TimeSeconds;
		JitterPoint = Dest.Location + VRand() * 400;
		JitterPoint.Z = Dest.Location.Z;
	}
	if ( bJittering )
	{
		if ( Level.TimeSeconds - JitterTime > 2.0 )
			bJittering = false;
		else
			SteerTarget = JitterPoint;
	}

	Dir = SteerTarget - V.Location;
	Dir.Z = 0;
	if ( VSize(Dir) < 120 )
	{
		V.Throttle = 0;
		V.Steering = 0;
		V.Rise = 0;
		return;
	}
	Dir = Normal(Dir);
	GetAxes(V.Rotation, X, Y, Z);
	Fwd = Dir Dot X;
	Str = Dir Dot Y;

	//Proportional throttle target: full speed when aimed at the target,
	//less when turning (Fwd = cosine of the angle to the target).
	ThrottleTarget = FClamp(Fwd, 0.0, 1.0);

	//CORNER BRAKING (v18, xBot skill): bots' native MoveToward
	//decelerates into sharp turns. The speed-adaptive lookahead keeps
	//Fwd high while turning (we aim at the NEXT node), so plain Fwd
	//throttle would power through corners - cut throttle when steering
	//hard.
	//TREAD CRAFT (v19 fix): ONSTreadCraft's native
	//InvertSteeringThrottleThreshold pivots the chassis when steering
	//is high AND throttle is low - aggressive corner braking left
	//tanks stuck pivoting in place forever. Tread tanks only get a
	//mild brake (0.25) so they keep driving through the turn.
	if ( V.IsA('ONSTreadCraft') )
		ThrottleTarget *= 1.0 - 0.25 * FClamp(Abs(Str) * 1.2, 0.0, 1.0);
	else
		ThrottleTarget *= 1.0 - 0.6 * FClamp(Abs(Str) * 1.2, 0.0, 1.0);

	//APPROACH DECELERATION (v18, xBot skill): bots slow to ARRIVE
	//instead of overshooting the destination and wiggling back. Ramp
	//throttle down inside the last 900u when no route remains.
	if ( !bRouteValid && VSize(SteerTarget - V.Location) < 900 )
		ThrottleTarget *= FMax(0.15, VSize(SteerTarget - V.Location) / 900.0);

//Close to the enemy: v25 ANTI-CAMP - a hard stop at 600u made
		//monsters camp at max range and never press the fight (xbots drive
		//toward the enemy and shoot on the move). Crawl at 25% throttle
		//inside 600u so turrets stay mostly stable; only stop fully inside
		//250u for point-blank aiming.
		if ( Enemy != None && Enemy.Health > 0 )
		{
			if ( VSize(Enemy.Location - V.Location) < 250 )
				ThrottleTarget = 0.0;
			else if ( VSize(Enemy.Location - V.Location) < 600 )
				ThrottleTarget = FMin(ThrottleTarget, 0.25);
		}

	//Proportional steering target with a dead zone (avoid tiny jitter
	//when the target is nearly dead ahead).
	if ( Abs(Str) < 0.05 )
		SteeringTarget = 0.0;
	else
		SteeringTarget = FClamp(Str * 2.0, -1.0, 1.0);

	//WALL AVOIDANCE (v18, xBot skill): override steering toward the
	//open side when a real wall blocks the path ahead (never when
	//close enough to drive straight at the destination, never for
	//fliers). AvoidWall overwrites SteeringTarget on a hit.
	if ( !Pawn.bCanFly && VSize(SteerTarget - V.Location) > 400 )
		AvoidWall(V, Speed, SteeringTarget);

	//INPUT SMOOTHING (v18, xBot skill): ramp throttle/steering toward
	//the targets instead of snapping them every tick - bots' native
	//MoveToward drives this way, and raw snaps are exactly what made
	//our monsters look jerky. Throttle eases slower (2.5/s) than
	//steering (3/s) so cornering stays crisp.
	SmoothThrottle = SmoothThrottle + (ThrottleTarget - SmoothThrottle) * FMin(1.0, 2.5 * DeltaTime);
	SmoothSteering = SmoothSteering + (SteeringTarget - SmoothSteering) * FMin(1.0, 3.0 * DeltaTime);
	V.Throttle = SmoothThrottle;
	V.Steering = SmoothSteering;

	//Rise/descend for flying AND hover vehicles. bCanFly covers the
	//chopper-craft (Cicada/Bomber/DualCicada); bScriptedRise is the stock
	//"AI should use Rise" hint on hover bikes (Manta) - without it the
	//bike sinks into water and gets stuck on the sea floor forever.
	//Submerged vehicles always surface (WaterVolume check) so a monster
	//that drives into a lake can climb back out.
	if ( Pawn.bCanFly || V.bScriptedRise || (V.PhysicsVolume != None && V.PhysicsVolume.bWaterVolume) )
	{
		if ( V.PhysicsVolume != None && V.PhysicsVolume.bWaterVolume )
			V.Rise = 1.0;   // underwater - surface first
		else
		{
			//PROPORTIONAL RISE (v18, xBot skill): altitude error scaled to a
			//400u band with a small dead zone - fliers GLIDE to the target
			//altitude instead of slamming Rise=±1 (the old bang-bang made
			//fast craft bob and lurch).
			AltErr = Dest.Location.Z - V.Location.Z;
			if ( AltErr > 60 )
				V.Rise = FClamp(AltErr / 400.0, 0.0, 1.0);
			else if ( AltErr < -60 )
				V.Rise = FClamp(AltErr / 400.0, -1.0, 0.0);
			else
				V.Rise = 0.0;
		}
	}
	else
		V.Rise = 0.0;

	//WATER ESCAPE (wheeled vehicles): Rise does nothing for wheeled/tread
	//craft - a Hellbender that drives off a beach into the sea sinks to the
	//bottom and slowly drowns the driver. If we're in a water volume,
	//abandon the destination; the Driving state immediately repicks a LAND
	//nav point (PickRoamDest is water-averse) and drives back out.
	if ( !Pawn.bCanFly && !V.bScriptedRise
		&& V.PhysicsVolume != None && V.PhysicsVolume.bWaterVolume )
	{
		RoamDest = None;
		bRouteValid = false;
	}
}

function PostBeginPlay()
{
	Super.PostBeginPlay();
}

//Possess is called twice: first with the monster pawn (Monster.PostBeginPlay),
//then with the VEHICLE (KDriverEnter -> C.Possess(Self)). MonsterController.
//Possess ends with WhatToDoNext(1), which our override routes into the
//Driving state when the new pawn is a vehicle. Nothing else needed here.
function Possess(Pawn aPawn)
{
	Super.Possess(aPawn);
	if ( IsDriving() )
	{
		//v18: fresh smoothing state per vehicle (stale values from a dead
		//vehicle would make the new one lurch for the first half second).
		SmoothThrottle = 0.0;
		SmoothSteering = 0.0;
		//v27 NATIVE-DRIVE EXPERIMENT: start every vehicle in native
		//MoveToward mode (ForMonsterContr / stock-bot style). If it creeps,
		//Tick flips to manual within ~2.5s (VMNATIVE log).
		bNativeDrive = true;
		NativeDriveStart = Level.TimeSeconds;
		NativeMaxSpeed = 0.0;
		GotoState('Driving');
	}
}

//This controller is only "a player" during the brief TryToDrive call
//(VehicleMonster.Timer toggles it). Otherwise bIsPlayer=false: scoreboards
//don't show us, stock MonsterController.FindNewEnemy (which targets any
//bIsPlayer pawn) won't make vanilla monsters attack us, and ScoreKill
//treats us as a monster. We still skip fellow VehicleMonsters here in case
//a damage-based SetEnemy sneaks through.
function bool FindNewEnemy()
{
	local Pawn BestEnemy;
	local bool bSeeNew, bSeeBest;
	local float BestDist, NewDist;
	local Controller C;

	if ( Level.Game.bGameEnded )
		return false;

	for ( C=Level.ControllerList; C!=None; C=C.NextController )
	{
		if ( C.bIsPlayer && (C.Pawn != None) )
		{
			//Never target fellow vehicle monsters (on foot or driving)
			if( VehicleMonster(C.Pawn) != None )
				continue;
			if( (ONSVehicle(C.Pawn) != None) && (VehicleMonster(ONSVehicle(C.Pawn).Driver) != None) )
				continue;

			if ( BestEnemy == None )
			{
				BestEnemy = C.Pawn;
				BestDist = VSize(BestEnemy.Location - Pawn.Location);
				bSeeBest = CanSee(BestEnemy);
			}
			else
			{
				NewDist = VSize(C.Pawn.Location - Pawn.Location);
				if ( !bSeeBest || (NewDist < BestDist) )
				{
					bSeeNew = CanSee(C.Pawn);
					if ( bSeeNew || (!bSeeBest && (NewDist < BestDist))  )
					{
						BestEnemy = C.Pawn;
						BestDist = NewDist;
						bSeeBest = bSeeNew;
					}
				}
			}
		}
	}

	if ( BestEnemy == Enemy )
		return false;

	if ( BestEnemy != None )
	{
		Enemy = BestEnemy;
		LastSeenTime = Level.TimeSeconds;
		return true;
	}
	return false;
}

//v25: true when the ground under the vehicle is solid + flat (center + 4
//cardinal samples at 0.65x the MESH radius, 150u spread). The Leviathan's
//deploy ANCHORS the station (PHYS_None) - on slopes/ledges the huge hull
//sinks into terrain = "embedded immediately". Never deploy on bad ground.
function bool GroundFlatUnder(Vehicle V)
{
	local int i;
	local vector Dir, HL, HN;
	local Actor Hit;
	local float GroundZ, R, H2;

	if ( V == None )
		return false;
	//v25: sample at the REAL hull radius (karma hull table), not the tiny
	//script cylinder - the Leviathan's cylinder is 260 but its hull is 950.
	R = V.CollisionRadius;
	H2 = V.CollisionHeight;
	class'InvasionProMod'.static.VehicleHullSize(V.Class, R, H2);
	Hit = Trace(HL, HN, V.Location - vect(0,0,1000), V.Location, false);
	if ( Hit == None || HN.Z < 0.5 )
		return false;
	GroundZ = HL.Z;
	for ( i = 0; i < 4; i++ )
	{
		if ( i == 0 ) Dir = vect(1,0,0);
		else if ( i == 1 ) Dir = vect(0,1,0);
		else if ( i == 2 ) Dir = vect(-1,0,0);
		else Dir = vect(0,-1,0);
		Hit = Trace(HL, HN, V.Location + Dir * R * 0.65 - vect(0,0,1000), V.Location + Dir * R * 0.65, false);
		if ( Hit == None || HN.Z < 0.5 || Abs(HL.Z - GroundZ) > 150 )
			return false;
	}
	return true;
}

//Deploy anchors the station (PHYS_None) where it stands, so it must have
//finished falling first. Deploying at spawn height froze it ~420u up.
function bool StationSettled(Vehicle V)
{
	local vector HL, HN;
	local Actor Hit;

	if ( V == None || Abs(V.Velocity.Z) > 30 )
		return false;
	Hit = Trace(HL, HN, V.Location - vect(0,0,1000), V.Location, false);
	return Hit != None && V.Location.Z - HL.Z < 150;
}

//Firing entry point used by the combat states. Driving: point the vehicle
//at the enemy and fire its weapons. Passenger seat (turret): fire the seat
//weapon (ChooseFireAt exists on both - ONSWeaponPawn extends Vehicle).
//On foot: stock monster attack. Never fires after the game ends.
//
// ForMonsterContr-inspired (FortInv): (a) jittered refire cadence so turrets
// don't fire like a metronome, (b) the Leviathan (ONSMobileAssaultStation)
// deploys before engaging so its main cannon is usable and undeploys when
// the enemy is gone (see Driving state), (c) attack craft use the alt-fire
// (rocket pod) against hover/air targets.
function bool FireWeaponAt(Actor A)
{
	local ONSVehicle V;
	local ONSWeaponPawn W;
	local vector TraceEnd;

	if(Level.Game != None && Level.Game.bGameEnded)
	{
		StopFiring();
		return false;
	}

	if(IsDriving())
	{
		if(A == None)
			A = Enemy;
		if(A == None)
			return false;

		Focus = A;      // v25: Focus only - MoveTarget must stay the route
		                // node the Driving state computed. Overwriting it
		                // with the enemy every 0.25s made monsters chase in
		                // a straight line (no route-following) and ram walls
		                // or camp at max range.

		//Aim point for the world-geometry LOS check: target's eye for
		//pawns, center mass for actors.
		TraceEnd = A.Location;
		if(Pawn(A) != None)
			TraceEnd += Pawn(A).EyeHeight * vect(0,0,1);
		else
			TraceEnd += A.CollisionHeight * 0.5 * vect(0,0,1);

		//MOBILE ASSAULT STATION (Leviathan): deploy as soon as the enemy is
		//in sight at ANY range. The deploy takes ~6s and anchors the station,
		//so it must start before the range-gated shot below, not inside it.
		if(Pawn.IsA('ONSMobileAssaultStation') && Pawn.IsInState('UnDeployed')
			&& LineOfSightTo(A) && StationSettled(Vehicle(Pawn))
			&& GroundFlatUnder(Vehicle(Pawn)))
		{
			Pawn.AltFire(0);
			return true;
		}

		if(VSize(A.Location - Pawn.Location) <= FireRange
			&& LineOfSightTo(A)
			//BIG-VEHICLE LOS GATE (2026-08-08): LineOfSightTo uses the
			//vehicle's eye height, so tall vehicles (Leviathan, tanks,
			//SPMA) can see AND fire over low walls. FastTrace is a
			//world-geometry-only check (never hits actors) from the
			//vehicle's eye to the target's center - genuine cover now
			//blocks fire.
			&& FastTrace(TraceEnd, Pawn.Location + Pawn.EyeHeight * vect(0,0,1))
			&& Level.TimeSeconds >= NextFireTime)
		{
			//Jittered refire (ForMonsterContr): randomize the next shot so
			//bursts feel organic; sustained DPS is unchanged on average.
			NextFireTime = Level.TimeSeconds + RefireTime * (0.5 + 0.5 * FRand());

			W = ONSWeaponPawn(Pawn);
			if(W != None)
			{
				//SEAT GUNNERS: the seat's Gun.Instigator is the main driver,
				//so BestMode/BotFire read the wrong controller's bFire. Fire
				//from this controller like ONSTurretController does.
				bFire = 1;
				Target = A;
				W.Fire(0);
				return true;
			}

			V = ONSVehicle(Pawn);
			if(V == None)
				return true;

			//MOBILE ASSAULT STATION (Leviathan): the tank cannon only fires
			//while Deployed (undeployed it uses the rocket pack). The deploy
			//itself starts above, at any range. Never fire mid-deploy.
			if(V.IsA('ONSMobileAssaultStation'))
			{
				if(!Pawn.IsInState('Deploying') && !Pawn.IsInState('UnDeploying'))
					V.ChooseFireAt(A);
				return true;
			}

			//ANTI-AIR (ForMonsterContr): attack craft vs hover/air targets
			//use the alt-fire (rocket pod) instead of the turret.
			if(Pawn.IsA('ONSAttackCraft')
				&& (A.IsA('ONSHoverCraft') || A.IsA('ONSAttackCraft')))
				Pawn.AltFire(0);
			else
				V.ChooseFireAt(A);
		}
		return true;
	}
	return Super.FireWeaponAt(A);
}

//CanAttack gate: on foot stock; driving uses range only.
function bool CanAttack(Actor Other)
{
	if(IsDriving())
	{
		if(Other == None || Pawn == None)
			return false;
		return (VSize(Other.Location - Pawn.Location) <= FireRange);
	}
	return Super.CanAttack(Other);
}

//StopFiring: vehicle version stops the vehicle weapons.
function StopFiring()
{
	local ONSVehicle V;
	local ONSWeaponPawn W;

	if(IsDriving())
	{
		W = ONSWeaponPawn(Pawn);
		if(W != None)
		{
			bFire = 0;
			W.VehicleCeaseFire(false);
			bCanFire = false;
			return;
		}
		V = ONSVehicle(Pawn);
		if(V != None)
			V.VehicleCeaseFire(false);
		bCanFire = false;
		return;
	}
	Super.StopFiring();
}

//=====================================================================
// State-dispatch guards: while driving, every path into the stock
// monster state machine is redirected into the Driving state instead.
//=====================================================================

function WhatToDoNext(byte CallingByte)
{
	if ( IsDriving() )
	{
		GotoState('Driving');
		return;
	}
	Super.WhatToDoNext(CallingByte);
}

function ExecuteWhatToDoNext()
{
	if ( IsDriving() )
	{
		GotoState('Driving');
		return;
	}
	Super.ExecuteWhatToDoNext();
}

function FightEnemy(bool bCanCharge)
{
	if ( IsDriving() )
	{
		GotoState('Driving');
		return;
	}
	Super.FightEnemy(bCanCharge);
}

function ChooseAttackMode()
{
	if ( IsDriving() )
	{
		GotoState('Driving');
		return;
	}
	Super.ChooseAttackMode();
}

function DoRangedAttackOn(Actor A)
{
	if ( IsDriving() )
	{
		GotoState('Driving');
		return;
	}
	Super.DoRangedAttackOn(A);
}

function DoCharge()
{
	if ( IsDriving() )
	{
		GotoState('Driving');
		return;
	}
	Super.DoCharge();
}

function DoStakeOut()
{
	if ( IsDriving() )
	{
		GotoState('Driving');
		return;
	}
	Super.DoStakeOut();
}

function DoTacticalMove()
{
	if ( IsDriving() )
	{
		GotoState('Driving');
		return;
	}
	Super.DoTacticalMove();
}

function bool DoWaitForLanding()
{
	if ( IsDriving() )
	{
		GotoState('Driving');
		return false;
	}
	return Super.DoWaitForLanding();
}

function WanderOrCamp(bool bMayCrouch)
{
	if ( IsDriving() )
	{
		GotoState('Driving');
		return;
	}
	Super.WanderOrCamp(bMayCrouch);
}

//Dodge warnings call Monster(Pawn) - skip entirely while driving.
function HearNoise(float Loudness, Actor NoiseMaker)
{
	if (NoiseMaker == None)
		return;
	Super.HearNoise(Loudness, NoiseMaker);
}

function ReceiveWarning(Pawn shooter, float projSpeed, vector FireDir)
{
	if ( IsDriving() )
		return;
	Super.ReceiveWarning(shooter, projSpeed, FireDir);
}

//AdjustAim hard-casts Monster(Pawn) (SplashDamage) - while driving the
//vehicle weapons aim themselves via ChooseFireAt, so skip it entirely.
function rotator AdjustAim(FireProperties FiredAmmunition, vector projStart, int aimerror)
{
	if ( IsDriving() )
		return Rotation;
	return Super.AdjustAim(FiredAmmunition, projStart, aimerror);
}

function EnemyChanged(bool bNewEnemyVisible)
{
	if ( IsDriving() )
		return;
	Super.EnemyChanged(bNewEnemyVisible);
}

function bool SetEnemy(Pawn NewEnemy, optional bool bHateMonster)
{
	//NO MONSTER ENEMIES (2026-08-08 v17): never fight ANY monster -
	//stock monsters included. Stock monsters acquire vehicle monsters as
	//"hated enemies" (DamageAttitudeTo -> SetEnemy(Other, true)) after
	//any splash hit and then hunt them constantly - the in-fighting the
	//tester saw. Only players/bots are valid enemies.
	if( NewEnemy != None )
	{
		if( Monster(NewEnemy) != None )
			return false;
		if( (ONSVehicle(NewEnemy) != None)
			&& (VehicleMonster(ONSVehicle(NewEnemy).Driver) != None) )
			return false;
	}

	//Set the enemy directly (works both driving and on foot; MonsterController
	//ChangeEnemy is avoided because it does Monster(Pawn) casts that break
	//when Pawn is a vehicle).
	if ( (NewEnemy == None) || (NewEnemy.Health <= 0) || (NewEnemy.Controller == None) || (NewEnemy == Enemy) )
		return false;
	Enemy = NewEnemy;
	LastSeenTime = Level.TimeSeconds;
	return true;
}

//NO MONSTER RETALIATION (2026-08-08 v17): the stock DamageAttitudeTo sets
//ANY attacker as a hated enemy when damaged - a stock monster that lands
//an accidental hit on our vehicle would make us chase it forever. Ignore
//all monster attackers (stock pawns, our own driver pawns, monster
//vehicles); only players/bots provoke us.
function DamageAttitudeTo(Pawn Other, float Damage)
{
	if ( Other == None )
		return;
	if ( Monster(Other) != None )
		return;
	if ( Vehicle(Other) != None && VehicleMonster(Vehicle(Other).Driver) != None )
		return;
	Super.DamageAttitudeTo(Other, Damage);
}
//=====================================================================
// Driving state: the monster's controller has been transferred into its
// vehicle (Pawn IS the ONSVehicle). Chase and shoot the enemy; hand back
// to stock monster AI when the monster is back on foot.
//
// CRITICAL: this state MUST yield. The engine has an "infinite loop in
// state code" guard - a bare Goto loop without a Sleep() aborts the state
// machine the first time the monster enters its vehicle, which silently
// breaks ALL driving/attacking behavior (the Critical you see in the
// server log). Sleep(0.35) below is the yield; it also paces enemy
// acquisition, route recomputation and weapon fire.
//=====================================================================

//Recomputes the path to Dest. Native FindPathTo fills RouteCache with
//navigation nodes; returns false if no path exists (caller falls back to
//driving straight at the target). Cached 2.5s so we don't repath every
//cadence tick.
function bool ComputeRoute(Actor Dest)
{
	local int i;

	if ( Dest == None )
	{
		bRouteValid = false;
		return false;
	}

	//Reuse a still-valid cached route to the same destination.
	if ( Dest == RouteDest && bRouteValid && RouteCache[0] != None
		&& Level.TimeSeconds - LastRouteTime < 2.5 )
		return true;

	RouteDest = Dest;
	LastRouteTime = Level.TimeSeconds;
	for ( i = 0; i < 16; i++ )
		RouteCache[i] = None;

	//2026-08-09 (v23): maps with NO Road/Hover/FlyingPathNode - native
	//FindPathTo is walking-pawn-oriented and fails or returns partial
	//routes for vehicles, so they drove straight at targets and rammed
	//walls. Hand-walk the base PathNode network instead - the monster
	//strictly follows the map's node paths. Applies to ALL vehicles:
	//ground craft use the geometry-checked walk, flying craft (Cicada/
	//DualCicada/DragonFly) follow the same base nodes without the
	//geometry checks. When vehicle pathnodes DO exist, native
	//pathfinding stays in charge.
	if ( Pawn != None && !MapHasVehiclePathNodes() )
	{
		bRouteValid = ManualRouteWalk(Dest.Location, true, Pawn.bCanFly);
		if ( bDebugRouteLog )
			LogRouteChoice("manual", Dest);
		return bRouteValid;
	}

	if ( FindPathTo(Dest.Location) != None )
	{
		RouteIndex = 0;
		//Skip nodes we're already on top of (pathfinder sometimes
		//returns the node we're standing at).
		while ( RouteIndex < 15 && RouteCache[RouteIndex] != None
			&& VSize(RouteCache[RouteIndex].Location - Pawn.Location) < 250 )
			RouteIndex++;
		bRouteValid = (RouteCache[RouteIndex] != None);
		if ( bDebugRouteLog )
			LogRouteChoice("native", Dest);
		return bRouteValid;
	}

	bRouteValid = false;
	if ( bDebugRouteLog )
		LogRouteChoice("native-fail", Dest);
	return false;
}

//Debug only (bDebugRouteLog): one line per route recompute showing which
//pathfinder ran and the classes of the nodes it returned.
function LogRouteChoice(string Branch, Actor Dest)
{
	local int i;
	local string S;

	for ( i = 0; i < 16 && RouteCache[i] != None; i++ )
		S = S $ string(RouteCache[i].Class) $ ",";
	Log("ROUTE_DBG branch="$Branch$" pawn="$Pawn.Class$" fly="$Pawn.bCanFly$" dest="$Dest$" vehNodes="$MapHasVehiclePathNodes()$" len="$i$" nodes="$S);
}

//Fallback roam destination when the native FindRandomDest fails (it can
//return None for vehicle pawns). Picks a random navigation point - cheap
//enough at the 10s roam cadence.
function NavigationPoint PickRandomNavPoint()
{
	local NavigationPoint N;
	local int i, Count;

	for ( N = Level.NavigationPointList; N != None; N = N.NextNavigationPoint )
		Count++;
	if ( Count == 0 )
		return None;

	i = Rand(Count);
	for ( N = Level.NavigationPointList; N != None && i > 0; N = N.NextNavigationPoint )
		i--;
	return N;
}

	//Roam destination with a distance preference + REACHABILITY CHECK
	//(2026-08-08, "copy the xbot skill"): stock bots only drive toward
	//destinations the native pathfinder can actually reach - driving
	//straight at an unreachable point just rams walls and the monster sits
	//stuck. Every candidate must have a real path (RouteReachable - native
	//FindPathTo OR the manual network walk on maps without vehicle
	//pathnodes, 2026-08-09). Prefer >2000u away so monsters actually cover
	//the map; remember the farthest reachable as a fallback; LAST RESORT is
	//any non-water nav point so a destination always exists (never camp).
	//Water-averse (ocean sink).
	function NavigationPoint PickRoamDest()
	{
		local NavigationPoint N, Best;
		local int i;

		N = FindRandomDest();
		if ( N != None && VSize(N.Location - Pawn.Location) > 800
			&& (N.PhysicsVolume == None || !N.PhysicsVolume.bWaterVolume)
			&& RouteReachable(N.Location) )
			return N;

		for ( i = 0; i < 12; i++ )
		{
			N = PickRandomNavPoint();
			if ( N == None )
				break;
			if ( N.PhysicsVolume != None && N.PhysicsVolume.bWaterVolume )
				continue;
			//Skip candidates that are too close to bother with - the
			//DriveLoop repick handles arrival/stopped anyway.
			if ( VSize(N.Location - Pawn.Location) < 1200 )
				continue;
			if ( !RouteReachable(N.Location) )
				continue;
			if ( VSize(N.Location - Pawn.Location) > 2000 )
				return N;   // far AND reachable - go
			if ( Best == None || VSize(N.Location - Pawn.Location) > VSize(Best.Location - Pawn.Location) )
				Best = N;
		}

		//Farthest reachable found (<2000u) - always have a destination.
		if ( Best != None )
			return Best;

		//Last resort: any non-water nav point so a destination always exists.
		for ( i = 0; i < 12; i++ )
		{
			N = PickRandomNavPoint();
			if ( N != None && (N.PhysicsVolume == None || !N.PhysicsVolume.bWaterVolume) )
				return N;
		}
		return None;
	}

//=====================================================================
// Driving state: the monster's controller has been transferred into its
// vehicle (Pawn IS the ONSVehicle). Chase and shoot the enemy; hand back
// to stock monster AI when the monster is back on foot.
//
// CRITICAL: this state MUST yield. The engine has an "infinite loop in
// state code" guard - a bare Goto loop without a Sleep() aborts the state
// machine the first time the monster enters its vehicle, which silently
// breaks ALL driving/attacking behavior. Sleep(0.35) below is the yield.
//=====================================================================
state Driving
{
Begin:
	if ( !IsDriving() )
	{
		SetCombatTimer();
		WhatToDoNext(1);
		stop;
	}

	bRouteValid = false;
	RouteDest = None;
	RouteIndex = 0;
	RoamTimer = Level.TimeSeconds;
	LastRoamMove = Level.TimeSeconds;

DriveLoop:
	//Vehicle destroyed while we were sleeping - back to foot AI.
	if ( !IsDriving() )
	{
		SetCombatTimer();
		WhatToDoNext(1);
		stop;
	}

	//TEST PARKED MODE: hold the vehicle in place. The native wheeled-craft
	//AI drives toward MoveTarget on its own, so we must clear EVERYTHING
	//(Enemy/MoveTarget/RoamDest/Focus) - zeroing Throttle in Tick alone is
	//not enough.
	if ( Pawn != None && Vehicle(Pawn) != None && Vehicle(Pawn).Driver != None
		&& VehicleMonster(Vehicle(Pawn).Driver) != None
		&& VehicleMonster(Vehicle(Pawn).Driver).bTestParked )
	{
		Enemy = None;
		MoveTarget = None;
		RoamDest = None;
		Focus = None;
		RouteDest = None;
		bRouteValid = false;
		StopFiring();
		Sleep(0.5);
		Goto('DriveLoop');
	}

	//Game over: stop firing and stop chasing (vehicles must go quiet).
	if ( Level.Game != None && Level.Game.bGameEnded )
	{
		StopFiring();
		MoveTarget = None;
		Focus = None;
		Enemy = None;
		Sleep(1.0);
		Goto('DriveLoop');
	}

	//Manage the destination: enemy, else random roam point.
	if ( (Enemy == None) || (Enemy.Health <= 0) )
		FindNewEnemy();

	if ( Enemy != None )
	{
		Focus = Enemy;
		if ( ComputeRoute(Enemy) )
			MoveTarget = RouteCache[RouteIndex];
		else
			MoveTarget = Enemy;      // no path - drive straight at them
		FireWeaponAt(Enemy);
	}
	else
	{
		//ROAM (no enemy): keep moving to random destinations. Repick when
		//(a) no dest, (b) reached it (distance check - vehicles don't
		//implement ReachedDestination reliably), (c) 10s cap (no camping -
		//2026-08-08: was 20s, monsters sat still too long), or (d) stopped
		//>2s while roaming (arrived or stuck - move on; was 4s).
		//UNDEPLOY the Leviathan first (ForMonsterContr): while Deployed the
		//station is anchored and can't move - undeploying takes ~6.3s, then
		//it drives normally. Only trigger from Deployed (never re-toggle
		//mid-animation; Tick zeroes inputs during UnDeploying).
		if ( Pawn != None && Pawn.IsA('ONSMobileAssaultStation')
			&& Pawn.IsInState('Deployed') )
			Pawn.AltFire(0);

		if ( VSize(Pawn.Velocity) >= 60 )
			LastRoamMove = Level.TimeSeconds;
		if ( RoamDest == None
			|| VSize(RoamDest.Location - Pawn.Location) < 600
			|| (Level.TimeSeconds - RoamTimer > 10)
			|| (VSize(Pawn.Velocity) < 60 && Level.TimeSeconds - LastRoamMove > 2.0) )
		{
			RoamDest = PickRoamDest();
			RoamTimer = Level.TimeSeconds;
			LastRoamMove = Level.TimeSeconds;
		}
		if ( RoamDest != None )
		{
			Focus = RoamDest;
			if ( ComputeRoute(RoamDest) )
				MoveTarget = RouteCache[RouteIndex];
			else
				MoveTarget = RoamDest;
		}
		else
			MoveTarget = None;
	}

	//v27 NATIVE DRIVE (ForMonsterContr): MoveToward with strafing drives
	//the vehicle like stock bots when bNativeDrive. If it creeps, Tick
	//flips bNativeDrive=false and we resume manual Throttle/Steering.
	if ( bNativeDrive && MoveTarget != None )
		MoveToward(MoveTarget, Focus, , true);

	//Yield! (see note above - no yield = engine infinite-loop guard = dead AI)
	//2026-08-08: 0.35 -> 0.25 for snappier hunt/roam response.
	Sleep(0.25);
	Goto('DriveLoop');
}

defaultproperties
{
	DeployWatchdogSecs=10.000000
	FireRange=6000.000000
	RefireTime=0.800000
	//bIsPlayer=false (like the reference MonsterDriverController.uc): no
	//PRI spawn, no scoreboard entries. The native wheeled-vehicle
	//replication keys off the controller CLASS (xBot = Bot = "player-type"),
	//not this flag. VehicleMonster.Timer flips it on briefly for TryToDrive.
}
