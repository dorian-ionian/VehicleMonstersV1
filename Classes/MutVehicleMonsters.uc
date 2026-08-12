//=============================================================================
// MutVehicleMonsters
//
// Spawns VehicleMonster vehicles (stock UT2004 vehicles acting as hostile
// monsters) around the map, and keeps respawning them as they are destroyed.
// Each monster is a STOCK vehicle subclass (VehicleMonsterManta, ...) with a
// VehicleMonsterController brain attached via the stock TryToDrive path -
// the same mechanism stock bots use to drive Onslaught vehicles, so all
// movement/weapons work without reimplementation.
//
// CONFIGURATION (VehicleMonstersV1.ini, [MutVehicleMonsters]):
//   bEnabled=True          - master switch
//   MonsterCount=4         - how many monsters to keep alive at once
//   RespawnDelay=30.0      - seconds before a destroyed monster respawns
//   SpawnRange=6000.0      - max distance from a random PlayerStart to spawn
//   bSpawnAtStart=True     - spawn the initial wave immediately on match start
//   bSpawnFlying=False     - allow flying monsters (Cicada/Bomber) to spawn
//   bSpawnHeavy=False      - allow heavy monsters (Goliath/IonTank/MAS)
//
// USAGE: add "VehicleMonstersV1.MutVehicleMonsters" to the mutator list.
//=============================================================================
class MutVehicleMonsters extends Mutator
	config(VehicleMonstersV1);

var config bool bEnabled;
var config int MonsterCount;
var config float RespawnDelay;
var config float SpawnRange;
var config bool bSpawnAtStart;
var config bool bSpawnFlying;
var config bool bSpawnHeavy;

//Spawned monster instances (server only).
var array<VehicleMonster> Monsters;
var bool bWaveSpawned;

event PostBeginPlay()
{
	local GameRules GR;

	Super.PostBeginPlay();

	if(Role == ROLE_Authority && bEnabled)
	{
		//CRITICAL: the engine refuses to spawn vehicles on gametypes with
		//bAllowVehicles=false (the stock factory gates on it too). Force it
		//on so the monster vehicles can spawn on any gametype.
		if(Level.Game != None)
			Level.Game.bAllowVehicles = true;

		//Attach the rules object: prevents vehicle monsters dying to
		//environmental damage (Killer==None), which would crash stock
		//TeamGame.ScoreKill (it dereferences Killer.PRI.Team).
		GR = Spawn(class'VehicleMonsterRules');
		if(GR != None)
		{
			if(Level.Game.GameRulesModifiers == None)
				Level.Game.GameRulesModifiers = GR;
			else
				Level.Game.GameRulesModifiers.AddGameRules(GR);
		}

		//Short initial delay; karma vehicles also need the level settled
		//before they can spawn (a timer, not PostBeginPlay).
		SetTimer(1.0, true);
	}
}

simulated function Timer()
{
	local int i, Alive;

	if(Role < ROLE_Authority || !bEnabled)
		return;

	//Initial wave - retry until PlayerStarts exist so SpawnMonster succeeds
	if(!bWaveSpawned)
	{
		if(CountPlayerStarts() == 0)
			return;   // timer re-fires in 1s

		bWaveSpawned = true;
		for(i = 0; i < MonsterCount; i++)
			SpawnMonster();

		//Maintenance cadence
		if(RespawnDelay > 1.0)
			SetTimer(RespawnDelay, true);
		return;
	}

	//Top up destroyed monsters
	for(i = Monsters.Length - 1; i >= 0; i--)
	{
		if(Monsters[i] == None || Monsters[i].bDeleteMe || Monsters[i].Health <= 0)
		{
			Monsters.Remove(i, 1);
			continue;
		}
		Alive++;
	}

	while(Alive < MonsterCount)
	{
		if(SpawnMonster() != None)
			Alive++;
		else
			break;   // can't spawn (no spot) - try again next timer
	}
}

//Counts the map's PlayerStarts (used to wait for map load before spawning).
function int CountPlayerStarts()
{
	local PlayerStart PS;
	local int Count;

	foreach AllActors(class'PlayerStart', PS)
	{
		if(PS != None)
			Count++;
	}
	return Count;
}

//Spawns one random monster at a random PlayerStart. The monster's own
//PostBeginPlay spawns + enters its vehicle (see VehicleMonster). Returns the
//monster (or None if no valid spot/class was found).
function VehicleMonster SpawnMonster()
{
	local VehicleMonster M;
	local PlayerStart PS;
	local int i, Spots, Pick;
	local vector SpawnLoc;
	local class<VehicleMonster> MClass;

	//Collect all PlayerStarts as candidate spawn points
	foreach AllActors(class'PlayerStart', PS)
	{
		if(PS == None)
			continue;
		Spots++;
	}

	if(Spots == 0)
		return None;

	//Pick a random spawn point
	Pick = Rand(Spots);
	i = 0;
	foreach AllActors(class'PlayerStart', PS)
	{
		if(PS == None)
			continue;
		if(i == Pick)
		{
			SpawnLoc = PS.Location;
			break;
		}
		i++;
	}

	MClass = PickMonsterClass();
	if(MClass == None)
		return None;

	M = Spawn(MClass, Self,, SpawnLoc + vect(0, 0, 200));
	if(M != None)
	{
		Monsters[Monsters.Length] = M;
		Log("MutVehicleMonsters: spawned " $ M.MonsterName);
	}
	return M;
}

//Picks a random monster class from the available pool, honoring the
//bSpawnFlying/bSpawnHeavy filters.
function class<VehicleMonster> PickMonsterClass()
{
	local array<class<VehicleMonster> > Pool;
	local int Pick;

	//Ground light/medium monsters - always allowed
	Pool[Pool.Length] = class'VehicleMonsterManta';
	Pool[Pool.Length] = class'VehicleMonsterScorpion';
	Pool[Pool.Length] = class'VehicleMonsterHellbender';
	Pool[Pool.Length] = class'VehicleMonsterScorpionSD';
	Pool[Pool.Length] = class'VehicleMonsterShockTank';

	if(bSpawnFlying)
	{
		Pool[Pool.Length] = class'VehicleMonsterCicada';
		Pool[Pool.Length] = class'VehicleMonsterDualCicada';
	}

	if(bSpawnHeavy)
	{
		Pool[Pool.Length] = class'VehicleMonsterGoliath';
		Pool[Pool.Length] = class'VehicleMonsterIonTank';
		Pool[Pool.Length] = class'VehicleMonsterLeviathan';
	}

	if(Pool.Length == 0)
		return None;

	Pick = Rand(Pool.Length);
	return Pool[Pick];
}

defaultproperties
{
	bEnabled=True
	MonsterCount=4
	RespawnDelay=30.000000
	SpawnRange=6000.000000
	bSpawnAtStart=True
	bSpawnFlying=False
	bSpawnHeavy=False
}
