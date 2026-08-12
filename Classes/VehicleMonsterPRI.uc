//=============================================================================
// VehicleMonsterPRI - a fake PlayerReplicationInfo used ONLY during vehicle
// entry, so the stock native KDriverEnter path sees a "real player" driver
// (FortInv pattern: ForMonsterContr attaches UseablePRI + bIsPlayer=True
// while calling UsedBy). The vehicle's native driver-stream setup keys off
// the driver having a PRI - without one, the client never receives the
// wheeled-vehicle state stream and the chassis stays frozen at spawn.
//
// The empty event/function overrides stop the stock PRI from doing anything
// (scoring, timers, replication) - it exists only to be non-None during the
// TryToDrive/KDriverEnter call. Same approach as FortInv's FakePRI.
//=============================================================================
class VehicleMonsterPRI extends PlayerReplicationInfo;

event PostBeginPlay();
simulated event PostNetBeginPlay();
simulated event PostNetReceive();
simulated function Destroyed();
function Reset();
function Timer();

defaultproperties
{
	PlayerName="Monster"
	RemoteRole=ROLE_None
	bNetNotify=False
	bAlwaysRelevant=False
}
