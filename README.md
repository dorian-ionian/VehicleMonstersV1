# VehicleMonstersV1

UT2004 mutator: spawns **monster-driven vehicles** (Cicadas, Goliaths, Ion
Tanks, Leviathans, Mantas, Scorpions...) that fight alongside/against the
players. Monsters pilot real vehicles and use their weapon seats.

## Files

- `Classes/` — all UnrealScript source (35 classes)
- `VehicleMonstersV1.ini` — mutator config (generated on first run)

## Usage

1. Compile with `ucc make` (`EditPackages=VehicleMonstersV1` is in
   `ut2004_make.ini`).
2. Add `VehicleMonstersV1.MutVehicleMonsters` to the server's mutator list,
   or append `?mutator=VehicleMonstersV1.MutVehicleMonsters` to the map line.

## Configuration (`VehicleMonstersV1.ini`)

| Key | Meaning |
|---|---|
| `bEnabled` | master switch |
| `MonsterCount` | how many monster vehicles to keep alive at once |
| `RespawnDelay` | seconds before a destroyed monster is replaced |
| `SpawnRange` | max distance from a random PlayerStart to spawn |
| `bSpawnAtStart` | spawn the initial wave on match start |
| `bSpawnFlying` | allow flying monsters (Cicada, Dual Cicada, DragonFly) |
| `bSpawnHeavy` | allow heavy monsters (Goliath, Ion Tank, Leviathan) |

## Development workflow

Compile, deploy to the redirect, and push source to this repo in one command
(from `System\`):

```
powershell -ExecutionPolicy Bypass -File .\BuildDeployPush.ps1 -Package VehicleMonstersV1 -RepoDir C:\Projects\VehicleMonstersV1
```

The built `.u` is moved to `..\Mods\System` (no copy left in `System\`),
uploaded to the web redirect, and the source is synced here and pushed.
