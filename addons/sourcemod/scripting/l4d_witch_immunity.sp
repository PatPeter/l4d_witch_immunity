/*
 * L4D2 Witch Immunity
 *
 * Fixes two witch exploits (found on Dead Center 4, c1m4_atrium, but the fixes work on every map):
 *
 * 1. Sniping: survivors far away (e.g. jumping on a ladder or a high floor) shoot a calm witch,
 *    and she runs up ladders after them. A witch that is not angry yet now ignores damage and
 *    bile from survivors farther than l4d_witch_immunity_range, or standing in a saferoom, so
 *    she can't be hurt or startled from there. Once she is angry, everyone can shoot her.
 *
 * 2. Saferoom: the survivor she is after runs back into the saferoom and she loses focus. When
 *    that happens she is calmed down again: she is replaced by a calm witch with the same health,
 *    at the spot where she first spawned. Until then, while her target is in the saferoom, no
 *    survivor can hurt her, so the others can't kill her while she waits at the door.
 *
 * Requires left4dhooks and the Actions extension.
 */

#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <left4dhooks>
#include <actions>

#define PLUGIN_VERSION "1.1"
#define TEAM_SURVIVOR  2
#define MAX_EDICTS     2049
#define CHECK_INTERVAL 0.25

public Plugin myinfo =
{
	name        = "L4D2 Witch Immunity",
	author      = "unigamia",
	description = "Stops witches being sniped from far away and losing focus when their target hides in the saferoom.",
	version     = PLUGIN_VERSION,
	url         = ""
};

ConVar g_cvEnable;
ConVar g_cvRange;
ConVar g_cvSaferoom;
ConVar g_cvHidingImmune;
ConVar g_cvCalm;
ConVar g_cvCalmDelay;
ConVar g_cvCalmSpot;
ConVar g_cvLog;

// Per witch entity index. g_iWitchRef[i] is the entity reference the data belongs to, so data
// from a removed witch is never used for a new entity that reuses the index.
int   g_iWitchRef[MAX_EDICTS];
bool  g_bAngry[MAX_EDICTS];
int   g_iTarget[MAX_EDICTS];          // userid of the survivor she is after, 0 = none
float g_fTargetHidingSince[MAX_EDICTS]; // game time the target entered a saferoom, 0 = not hiding
float g_vSpawnPos[MAX_EDICTS][3];
float g_vSpawnAng[MAX_EDICTS][3];
bool  g_bCalming[MAX_EDICTS];        // a replacement is already queued

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	if (GetEngineVersion() != Engine_Left4Dead2)
	{
		strcopy(error, err_max, "This plugin only supports Left 4 Dead 2.");
		return APLRes_SilentFailure;
	}
	return APLRes_Success;
}

public void OnPluginStart()
{
	CreateConVar("l4d_witch_immunity_version", PLUGIN_VERSION, "L4D2 Witch Immunity version",
		FCVAR_DONTRECORD);
	g_cvEnable    = CreateConVar("l4d_witch_immunity_enable", "1",
		"1 = plugin on, 0 = off.", _, true, 0.0, true, 1.0);
	g_cvRange     = CreateConVar("l4d_witch_immunity_range", "600",
		"A witch that is not angry yet ignores damage and bile from survivors farther away than this (units). 0 = no range limit.", _, true, 0.0);
	g_cvSaferoom  = CreateConVar("l4d_witch_immunity_saferoom", "1",
		"1 = a witch that is not angry yet also ignores damage and bile from survivors standing in a saferoom.", _, true, 0.0, true, 1.0);
	g_cvHidingImmune = CreateConVar("l4d_witch_immunity_hiding_immune", "1",
		"1 = an angry witch can't be hurt by any survivor while her target is standing in a saferoom.", _, true, 0.0, true, 1.0);
	g_cvCalm      = CreateConVar("l4d_witch_immunity_calm", "1",
		"1 = calm an angry witch down again when she loses focus on her target (target hides in a saferoom, or she gives up while the target is still standing).", _, true, 0.0, true, 1.0);
	g_cvCalmDelay = CreateConVar("l4d_witch_immunity_calm_delay", "2.0",
		"Seconds her target must stay in a saferoom before the witch is calmed down.", _, true, 0.0);
	g_cvCalmSpot  = CreateConVar("l4d_witch_immunity_calm_spot", "0",
		"Where the calmed witch sits. 0 = where she first spawned, 1 = where she is now.", _, true, 0.0, true, 1.0);
	g_cvLog       = CreateConVar("l4d_witch_immunity_log", "1",
		"1 = write blocked hits and calm-downs to the server console/log.", _, true, 0.0, true, 1.0);
	AutoExecConfig(true, "l4d_witch_immunity");

	HookEvent("witch_harasser_set", Event_WitchHarasserSet);
	HookEvent("witch_killed",       Event_WitchKilled);

	CreateTimer(CHECK_INTERVAL, Timer_Check, _, TIMER_REPEAT);

	// Late load: pick up witches that already exist (their spawn spot is their current spot).
	int ent = -1;
	while ((ent = FindEntityByClassname(ent, "witch")) != -1)
	{
		TrackWitch(ent);
		g_bAngry[ent] = GetEntPropFloat(ent, Prop_Send, "m_rage") >= 1.0;
	}
}

// ---------------------------------------------------------------------------------------------
// Witch tracking
// ---------------------------------------------------------------------------------------------

public void OnEntityCreated(int entity, const char[] classname)
{
	if (entity > MaxClients && entity < MAX_EDICTS && StrEqual(classname, "witch"))
		SDKHook(entity, SDKHook_SpawnPost, OnWitchSpawnPost);
}

void OnWitchSpawnPost(int entity)
{
	TrackWitch(entity);
}

void TrackWitch(int witch)
{
	g_iWitchRef[witch]          = EntIndexToEntRef(witch);
	g_bAngry[witch]             = false;
	g_iTarget[witch]            = 0;
	g_fTargetHidingSince[witch] = 0.0;
	g_bCalming[witch]           = false;
	GetEntPropVector(witch, Prop_Data, "m_vecAbsOrigin", g_vSpawnPos[witch]);
	GetEntPropVector(witch, Prop_Data, "m_angAbsRotation", g_vSpawnAng[witch]);
	SDKHook(witch, SDKHook_OnTakeDamage, OnWitchTakeDamage);
}

bool IsTrackedWitch(int witch)
{
	return witch > MaxClients && witch < MAX_EDICTS && g_iWitchRef[witch] != 0
		&& EntRefToEntIndex(g_iWitchRef[witch]) == witch;
}

public void OnEntityDestroyed(int entity)
{
	if (entity > MaxClients && entity < MAX_EDICTS && g_iWitchRef[entity] != 0
		&& EntRefToEntIndex(g_iWitchRef[entity]) == entity)
	{
		g_iWitchRef[entity] = 0;
	}
}

void Event_WitchHarasserSet(Event event, const char[] name, bool dontBroadcast)
{
	int witch  = event.GetInt("witchid");
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (!IsTrackedWitch(witch) || client <= 0)
		return;

	g_bAngry[witch]             = true;
	g_iTarget[witch]            = GetClientUserId(client);
	g_fTargetHidingSince[witch] = 0.0;
}

void Event_WitchKilled(Event event, const char[] name, bool dontBroadcast)
{
	int witch = event.GetInt("witchid");
	if (witch > MaxClients && witch < MAX_EDICTS)
		g_iWitchRef[witch] = 0;
}

// ---------------------------------------------------------------------------------------------
// Fix 1: a calm witch can't be hurt or startled from far away or from a saferoom
// ---------------------------------------------------------------------------------------------

Action OnWitchTakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype)
{
	if (ShouldIgnoreAttacker(victim, attacker))
	{
		damage = 0.0;
		return Plugin_Handled;
	}
	return Plugin_Continue;
}

public Action L4D2_Infected_HitByVomitJar(int victim, int &attacker)
{
	if (ShouldIgnoreAttacker(victim, attacker))
		return Plugin_Handled;
	return Plugin_Continue;
}

bool ShouldIgnoreAttacker(int witch, int attacker)
{
	if (!g_cvEnable.BoolValue || !IsTrackedWitch(witch))
		return false;
	if (attacker < 1 || attacker > MaxClients || !IsClientInGame(attacker)
		|| GetClientTeam(attacker) != TEAM_SURVIVOR)
		return false;

	if (g_bAngry[witch])
		return g_cvHidingImmune.BoolValue && IsTargetHiding(witch, attacker);

	float attackerPos[3], witchPos[3];
	GetClientAbsOrigin(attacker, attackerPos);
	GetEntPropVector(witch, Prop_Data, "m_vecAbsOrigin", witchPos);

	float range = g_cvRange.FloatValue;
	float dist  = GetVectorDistance(attackerPos, witchPos);
	bool tooFar   = range > 0.0 && dist > range;
	bool inSafe   = g_cvSaferoom.BoolValue && IsPositionInSaferoom(attackerPos);
	if (!tooFar && !inSafe)
		return false;

	if (g_cvLog.BoolValue)
	{
		static float s_fLastLog[MAXPLAYERS + 1];
		float now = GetGameTime();
		if (now - s_fLastLog[attacker] > 2.0 || now < s_fLastLog[attacker])
		{
			s_fLastLog[attacker] = now;
			LogMessage("Blocked hit on calm witch %d by %N (%.0f units away%s).",
				witch, attacker, dist, inSafe ? ", in saferoom" : "");
		}
	}
	return true;
}

bool IsPositionInSaferoom(float pos[3])
{
	return L4D_IsPositionInFirstCheckpoint(pos) || L4D_IsPositionInLastCheckpoint(pos);
}

// An angry witch whose target is standing in a saferoom can't be hurt by any survivor, so the
// others can't kill her while she is stuck waiting at the door. Logged at most every 2 s.
bool IsTargetHiding(int witch, int attacker)
{
	int target = GetUprightTarget(witch);
	if (target == 0)
		return false;

	float pos[3];
	GetClientAbsOrigin(target, pos);
	if (!IsPositionInSaferoom(pos))
		return false;

	if (g_cvLog.BoolValue)
	{
		static float s_fLastLog[MAXPLAYERS + 1];
		float now = GetGameTime();
		if (now - s_fLastLog[attacker] > 2.0 || now < s_fLastLog[attacker])
		{
			s_fLastLog[attacker] = now;
			LogMessage("Blocked hit on angry witch %d by %N: her target %N is in the saferoom.",
				witch, attacker, target);
		}
	}
	return true;
}

// ---------------------------------------------------------------------------------------------
// Fix 2: calm the witch down again when she loses focus on her target
// ---------------------------------------------------------------------------------------------

// Returns the survivor the witch is after if that survivor is in game, alive and standing.
int GetUprightTarget(int witch)
{
	int client = GetClientOfUserId(g_iTarget[witch]);
	if (client <= 0 || !IsClientInGame(client) || !IsPlayerAlive(client)
		|| GetClientTeam(client) != TEAM_SURVIVOR)
		return 0;
	if (GetEntProp(client, Prop_Send, "m_isIncapacitated") || GetEntProp(client, Prop_Send, "m_isHangingFromLedge"))
		return 0;
	return client;
}

// Target hid in a saferoom for l4d_witch_immunity_calm_delay seconds.
Action Timer_Check(Handle timer)
{
	if (!g_cvEnable.BoolValue || !g_cvCalm.BoolValue)
		return Plugin_Continue;

	float now = GetGameTime();
	for (int witch = MaxClients + 1; witch < MAX_EDICTS; witch++)
	{
		if (!g_bAngry[witch] || g_bCalming[witch] || !IsTrackedWitch(witch))
			continue;

		int target = GetUprightTarget(witch);
		if (target == 0)
		{
			g_fTargetHidingSince[witch] = 0.0;
			continue;
		}

		float pos[3];
		GetClientAbsOrigin(target, pos);
		if (!IsPositionInSaferoom(pos))
		{
			g_fTargetHidingSince[witch] = 0.0;
			continue;
		}

		if (g_fTargetHidingSince[witch] == 0.0 || now < g_fTargetHidingSince[witch])
			g_fTargetHidingSince[witch] = now;
		else if (now - g_fTargetHidingSince[witch] >= g_cvCalmDelay.FloatValue)
			QueueCalm(witch, "target is hiding in the saferoom");
	}
	return Plugin_Continue;
}

// She gives up the chase (retreats or goes back to idle/wandering) while her target is still
// standing: she lost focus.
public void OnActionCreated(BehaviorAction action, int actor, const char[] name)
{
	if (name[0] != 'W' || actor <= MaxClients || actor >= MAX_EDICTS)
		return;
	if (!StrEqual(name, "WitchRetreat") && !StrEqual(name, "WitchIdle") && !StrEqual(name, "WitchWander"))
		return;
	if (!g_cvEnable.BoolValue || !g_cvCalm.BoolValue)
		return;
	if (!g_bAngry[actor] || g_bCalming[actor] || !IsTrackedWitch(actor))
		return;
	if (GetUprightTarget(actor) == 0)
		return;   // normal retreat after incapping/killing her target, or the target left

	QueueCalm(actor, name);
}

void QueueCalm(int witch, const char[] reason)
{
	g_bCalming[witch] = true;
	DataPack pack = new DataPack();
	pack.WriteCell(EntIndexToEntRef(witch));
	pack.WriteString(reason);
	// Never remove an entity from inside its own AI callback: do it next frame.
	RequestFrame(Frame_Calm, pack);
}

void Frame_Calm(DataPack pack)
{
	pack.Reset();
	int witch = EntRefToEntIndex(pack.ReadCell());
	char reason[64];
	pack.ReadString(reason, sizeof(reason));
	delete pack;

	if (witch == INVALID_ENT_REFERENCE || !IsTrackedWitch(witch))
		return;
	if (GetEntProp(witch, Prop_Data, "m_iHealth") <= 0)
		return;

	float pos[3], ang[3];
	if (g_cvCalmSpot.IntValue == 1)
	{
		GetEntPropVector(witch, Prop_Data, "m_vecAbsOrigin", pos);
		GetEntPropVector(witch, Prop_Data, "m_angAbsRotation", ang);
	}
	else
	{
		pos = g_vSpawnPos[witch];
		ang = g_vSpawnAng[witch];
	}

	int health    = GetEntProp(witch, Prop_Data, "m_iHealth");
	int maxHealth = GetEntProp(witch, Prop_Data, "m_iMaxHealth");
	char model[PLATFORM_MAX_PATH];
	GetEntPropString(witch, Prop_Data, "m_ModelName", model, sizeof(model));

	float origSpawnPos[3], origSpawnAng[3];
	origSpawnPos = g_vSpawnPos[witch];
	origSpawnAng = g_vSpawnAng[witch];

	g_iWitchRef[witch] = 0;
	RemoveEntity(witch);

	int calm = L4D2_SpawnWitch(pos, ang);
	if (calm <= MaxClients || !IsValidEntity(calm))
	{
		LogError("Could not spawn a calm witch to replace witch %d (%s).", witch, reason);
		return;
	}

	if (model[0] != '\0')
		SetEntityModel(calm, model);
	if (maxHealth > 0)
		SetEntProp(calm, Prop_Data, "m_iMaxHealth", maxHealth);
	SetEntProp(calm, Prop_Data, "m_iHealth", health);
	SetEntPropFloat(calm, Prop_Send, "m_rage", 0.0);

	// Keep her first spawn spot, so calming her again sends her back to the same place.
	if (calm < MAX_EDICTS)
	{
		if (!IsTrackedWitch(calm))
			TrackWitch(calm);
		g_vSpawnPos[calm] = origSpawnPos;
		g_vSpawnAng[calm] = origSpawnAng;
	}

	if (g_cvLog.BoolValue)
		LogMessage("Witch %d lost focus (%s): replaced by calm witch %d with %d HP at %.0f %.0f %.0f.",
			witch, reason, calm, health, pos[0], pos[1], pos[2]);
}
