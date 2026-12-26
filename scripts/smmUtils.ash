since r26249;
import <smmResourcePlanner.ash>
import <smmBanishTimeline.ash>
import <smmResourcePreparation.ash>
import <smmValue.ash>
import <smmRecoveryPolicy.ash>
import <smmExternal.ash>

string __smm_utils_version = "1.0";

// Console prompts ignore the timeout in headless runs. Keep the native
// prompt here so all interactive questions wait at most one minute.
boolean smmUtilsConfirm(string question, boolean defaultAnswer) {
 if (is_headless()) return defaultAnswer;
 return user_confirm(question, 60000, defaultAnswer);
}

// Interpreter-local cooperative boundary. The caller installs and restores
// its typed callback; an empty adapter preserves standalone native behavior.
string smmAcquisitionBuyAdapter;
string smmAcquisitionCraftAdapter;
boolean smmAcquisitionBuying;
boolean smmAcquisitionCrafting;
boolean smmAcquisitionMayCreate(int quantity,item product) {
 if (quantity<1 || product==$item[none] || smmAcquisitionCrafting) return false;
 if (smmAcquisitionCraftAdapter=="") return true;
 try {
  smmAcquisitionCrafting=true;
  string adapter=smmAcquisitionCraftAdapter;
  return call boolean adapter(quantity,product);
 } finally { smmAcquisitionCrafting=false; }
}
// The standing price cap for a purchase with no explicit limit: twice the
// current mall price, or the NPC store's price for an item the mall doesn't
// price. 0 means the price is unknown, so nothing may be bought.
int smmAcquisitionStandingCap(int mallPrice,int npcPrice) {
 return mallPrice>0 ? 2*mallPrice : max(0,npcPrice);
}
int smmAcquisitionStandingCap(item it) {
 int mallPrice=mall_price(it);
 return smmAcquisitionStandingCap(mallPrice,mallPrice>0 ? 0 : npc_price(it));
}
int smmAcquisitionBuy(int quantity,item it,int limit) {
 if (quantity<1 || it==$item[none] || limit<0 || smmAcquisitionBuying) return 0;
 if (smmAcquisitionBuyAdapter=="") {
  // A native buy() with limit 0 has no price limit. Without an adapter, 0
  // means the standing cap instead.
  if (limit==0) limit=smmAcquisitionStandingCap(it);
  return limit>0 ? buy(quantity,it,limit) : 0;
 }
 int acquired;
 try {
  smmAcquisitionBuying=true;
  string adapter=smmAcquisitionBuyAdapter;
  acquired=call int adapter(quantity,it,limit);
 } finally { smmAcquisitionBuying=false; }
 return max(0,min(quantity,acquired));
}

boolean smmAcquisitionRetrieve(int quantity,item it) {
 if (quantity<1 || it==$item[none]) return false;
 if (smmAcquisitionBuyAdapter=="") return retrieve_item(quantity,it);
 int missing=max(0,quantity-item_amount(it));
 // Captured: a refused transfer falls through to the next source and the
 // final count, instead of aborting the caller.
 boolean moved;
 if (missing>0 && closet_amount(it)>0) moved=take_closet(min(missing,closet_amount(it)),it);
 missing=max(0,quantity-item_amount(it));
 if (missing>0 && can_interact() && storage_amount(it)>0) moved=take_storage(min(missing,storage_amount(it)),it);
 missing=max(0,quantity-item_amount(it));
 if (missing>0 && it.tradeable) smmAcquisitionBuy(missing,it,0);
 return item_amount(it)>=quantity;
}

// KoLmafia's autoBuyPriceLimit for one capped retrieval. It never raises the
// configured limit. A refusal is -1, not 0: during an automated purchase
// KoLmafia takes 0 for an outdated default and resets it to 20,000.
int smmAcquisitionRetrievalLimit(int configured,int cap) {
 return configured>0 && cap>0 ? min(configured,cap) : -1;
}
// The cap for a retrieval that follows a purchase attempt: the standing cap, or
// the unit cost already approved for that attempt when that is lower. The mall
// price can rise once the attempt has bought the cheap copies.
int smmAcquisitionFallbackCap(int standingCap,int approvedCost) {
 return approvedCost>0 ? min(standingCap,approvedCost) : standingCap;
}
string smmAcquisitionRetrieveHook; // offline tests replace the native retrieval
// Retrieve without automatically buying anything priced above cap Meat; a cap
// of 0 or less buys nothing. The user's buyScript is off meanwhile, because it
// could buy on its own. Both settings return on every exit, including an abort.
boolean smmAcquisitionRetrieveCapped(int quantity,item it,int cap) {
 string configured=smmRecoveryProperty("autoBuyPriceLimit");
 string buyScript=smmRecoveryProperty("buyScript");
 try {
  smmRecoverySetProperty("buyScript","");
  smmRecoverySetProperty("autoBuyPriceLimit",smmAcquisitionRetrievalLimit(configured.to_int(),cap).to_string());
  if (smmAcquisitionRetrieveHook!="") return call boolean smmAcquisitionRetrieveHook(quantity,it);
  return smmAcquisitionRetrieve(quantity,it);
 } finally {
  smmRecoverySetProperty("autoBuyPriceLimit",configured);
  smmRecoverySetProperty("buyScript",buyScript);
 }
}

// Museum guards, defined with smmMuseumSaleQuantity below
boolean museumSafeCreate(int quantity, item it);
boolean museumSafeUse(int quantity, item it);
boolean smmMuseumMaySpend(item it, int quantity);
boolean smmMuseumFoldSourcesSpare(item into);
boolean smmRestoreMP(int target);
boolean smmRestoreOwnedMP(int target);
string smmMuseumGuardMacro(string macro);


/*
A collection of utilities for Kingdom of Loathing.

To use the functions from this ASH file in the gCLI, do this:
using smmUtils.ash;

You can then call any function in this file from the command line. For example:
itemDescription (pantogram pants);
     NOTE this ^ space between the name of the subroutine and the parenthesis is important for some reason

Functions without any params must be called without the empty parens (), e.g.:
timeToRollover;

To stop using this on the gCLI, do:
get commandLineNamespace
set commandLineNamespace=
(if you have other files that you are "using", the first command will show them -- you'll
have to re-"using" them after resetting the name space)

@author Sacha Mallais (TQuilla #2771003)
*/

// -------------------------------------
// DATA TYPES, CONSTANTS, AND DATA
// -------------------------------------

// aborts with abortString if asserted is not true
void assert(boolean asserted, string abortString) {
	if (!asserted)
		abort("assertion failed: " + abortString);
}



record IntRange {
	int top;
	int bottom;
};



// abstracts the notion of an adventure to include not just a location but also item uses and skill uses.
// this uniquely identifies a single method to start an adventure
// One and only one field should be filled out, all others should be none / empty.
record AdventureRecord {
	location locationToUse;
	skill skillToUse;
	item itemToUse;
	string funcString; // name of a function called with "call"
};



record ChoiceRecord {
   int choiceNum;
   string choiceString;
};



record ItemDropRecord {
   item drop;
   int rate;
   string type;
};

// this uniquely identifies a single action to take in combat
// One and only one field should be filled out, all others should be false/none.
record ActionRecord {
	boolean attack;
	boolean pickpocket;
	skill skillToUse;
	item itemToUse;
	item item2ToUse;
};



// record BanishRecord {
// 	skill skillUsed;
// 	int turnUsed;
// 	monster monsterBanished;
// 	phylum phylumBanished;
// };

record BanishTrackRecord {
	monster targettedMonster;
	phylum targettedPhylum; // only used with banishing
	skill skillUsed;
	int turnUsed; // the turn count on which the banish or tracker skill was used
};


record PrioritySkillRecord {
	skill theSkill;			// OLD
	item theItem;        	// OLD item to equip/use(?) to enable/cast(?) the skill
	int mpCost;             // estimated cost of the skill in mp
	int meatCost;           // estimated cost of the skill in meat -- use the default cost of a turn if the skill costs turns (such as Batter Up!)
	float priority;         // whole part is the group, fractional part only affects which is chosen if usesAvailable are equal
	int usesAvailable;      // number available to use assuming all conditions are met (i.e. the item is worn, have enough mana, etc.)
	boolean isAvailableNow; // if we had uses available, could we cast it now?
	familiar theFamiliar;   // an active familiar required to grant this skill; never switched implicitly
};


// the final version of the priority scheme
record PriorityRecord {
	string cliExecuteString;   // when this game object is used outside of combat (skill, potion, item)
	string customCombatString; // when this game object is used in combat (skill, item, potion, combat item)
	string maximizeString;	   // NEW string to run through maximize to ensure we are dressed properly
	int mpCost;                // estimated cost of the skill in mp
	int meatCost;              // estimated cost of the skill in meat -- use the default cost of a turn if the skill costs turns (such as Batter Up!)
	int duration;              // duration of the effect, if applicable
	float priority;            // whole part is the group, fractional part only affects which is chosen if other things are equal
	int usesAvailable;         // number available to use assuming all conditions are met (i.e. the item is worn, have enough mana, etc.)
	boolean isAvailableNow;    // if we had uses available, could we cast it now?
};



// represents a single buff, with its buff amount, duration, opportunity cost, and effect. for use with analysis tools such as buffColdRes
record AnalyzeRecord {
	int buffAmount; // amount of the buff, either in percent or absolute terms
	boolean buffIsPercentBased;
	int duration;
	int opportunityCost; // turn cost, spleen cost, etc.
	effect theEffect;
	string activationString; // CLI string where %d is number of activations, e.g. "synthesize %d Synthesis: Cold". default activations are handled automatically (use, chew, eat, drink)
};



int kMaxInt = 2147483647;
int kMinInt = -2147483648;
int kUnlimitedUses = 1000; // a number we could never expect to use in a day
int kIndefiniteBanish = 500; // roughly the most turns we can expect to do in a day

// The value of a turn: smm.TurnValue, else 4,500 (measured 2026-11-29).
// valueOfAdventure is not a fallback: unset, KoLmafia defaults it to 500.
int kTurnValue = "smm.TurnValue".get_property() == "" ? 4500 : get_property("smm.TurnValue").to_int();

item kSpleenItem = $item[grim fairy tale];
item kFillerSpleenItem = $item[prismatic wad];
float kTurnsPerSpleen = 1.88;
int kSpleenValue = kTurnsPerSpleen * kTurnValue; // the value of a spleen point

// int kCraftingTurnValue = min(2 * kSpleenValue / 11, // 2 spleen is 11 turns of crafting
// 							mall_price($item[Inigo's Incantation of Inspiration]) / 4);
int kCraftingTurnValue = 750; // somewhere between 500 and 1000 probably

// number of turns we expect to run today
int kExpectedDailyTurns = 500;

float kExpectedDamageSafetyFactor = 1.10;

float kPersueFamiliarIfOver = 1.0/3.0; // if a familiar is this much progress into getting a drop, include it as a default familiar choice (among other things, such as inclusion in mummery)
if (!can_interact()) kPersueFamiliarIfOver = 2.0/3.0; // get closer to done before including in default processing if we're in ronin

int gUnrestrictedManaToSave = 150; // save at least this much mana by default

string kDefaultMood = "current";
string kNoMood = "apathetic";

string kFloundrySpotsKey = "_floundryFishingSpots";

string kHadGoalsKey = "smm.HadGoals";

string kDCPropertyPrefix = "_smm.DCTop10For"; // no longer written: rankings live in the Museum ranking store (smmMuseumStore)

string kSavedOutfitKeyPrefix = "_smm.SavedOutfit";
string kSavedFamiliarKeyPrefix = "_smm.SavedFamiliar";
string kSavedFamiliarEquipKeyPrefix = "_smm.SavedFamiliarEquipment";
string kDefaultOutfit = "base";

// Count each explicit skill command once. This is a conservative setup budget
// for straight-line macros, not an interpreter for repeat/goto control flow.
skill [int] smmListedMacroSkills(string macro) {
	skill [int] result;
	matcher commands=create_matcher("(?i)(?:^|;)\\s*skill\\s+([^;]+)",macro);
	while (commands.find()) result[count(result)]=commands.group(1).to_skill();
	return result;
}

int smmListedSkillMPCost(string macro) {
	int result;
	foreach i, cast in smmListedMacroSkills(macro) if (cast!=$skill[none]) result+=mp_cost(cast);
	return result;
}

// The live pools, read only when another owner holds something: without a hold
// callers never look at them, and reading them can cost server requests.
SmmRPResource [string] smmRPResourcesForHolds(string owner,SmmRPReservation [int] holds) {
	SmmRPResource [string] none;
	foreach i, hold in holds if (hold.owner!=owner && hold.units>0) return smmRPLiveResources();
	return none;
}

string smmRPGuardMacro(string macro,string owner,SmmRPResource [string] resources,SmmRPReservation [int] holds) {
	boolean relevant;
	foreach i, hold in holds if (hold.owner!=owner && hold.units>0 && !hold.resource.starts_with("organ.")) relevant=true;
	if (!relevant) return macro;
	macro=replace_all(create_matcher("(?m)^\\s*#[^\\r\\n]*(?:\\r?\\n|$)",macro),"");
	macro=replace_string(replace_string(replace_string(macro,"\r\n",";"),"\n",";"),"\r",";");
	int heldMP=smmRPReservedForOthers("mp.current",owner,holds);
	int [string] remaining;
	foreach id, pool in resources remaining[id]=smmRPSpendable(id,owner,resources,holds);
	boolean loops=create_matcher("(?i)(?:^|;)\\s*(?:repeat|goto|while|sub|call)\\b",macro).find();
	string guarded;
	foreach i, command in split_string(macro,";") {
		matcher cast=create_matcher("(?i)^\\s*skill\\s+(.+?)\\s*$",command);
		if (cast.find()) {
			skill sk=cast.group(1).to_skill();
			if (sk==$skill[none]) return "abort Resource planner: unrecognized skill in a reserved macro;";
			foreach id, cost in smmRPSkillCosts(sk) {
				if (cost<1 || smmRPReservedForOthers(id,owner,holds)==0) continue;
				if (id!="mp.current" && loops) return "abort Resource planner: repeated daily-resource skill needs a bounded worker;";
				if (remaining[id]<cost) return "abort Resource planner: macro would spend held "+id+";";
				remaining[id]-=cost;
			}
			// This server-side guard is inside the loop/conditional, immediately
			// before each cast, so repetition cannot cross an MP hold.
			if (heldMP>0 && mp_cost(sk)>0) guarded+="abort mpbelow "+(heldMP+mp_cost(sk))+";";
		}
		guarded+=command+";";
	}
	return guarded;
}

record SmmMuseumMacroUse {
 boolean valid;
 boolean repeats;
 int [item] uses;
};
SmmMuseumMacroUse smmMuseumMacroUses(string macro) {
 SmmMuseumMacroUse result; result.valid=true;
 macro=replace_all(create_matcher("(?m)^\\s*#[^\\r\\n]*(?:\\r?\\n|$)",macro),"");
 macro=replace_string(replace_string(replace_string(macro,"\r\n",";"),"\n",";"),"\r",";");
 result.repeats=create_matcher("(?i)(?:^|;)\\s*(?:repeat|goto|while|sub|call)\\b",macro).find();
 foreach i, command in macro.split_string(";") {
  matcher useItem=create_matcher("(?i)^\\s*(?:use|item)\\b(.*?)\\s*$",command);
  if (!useItem.find()) continue;
  string body=replace_all(create_matcher("^\\s+|\\s+$",useItem.group(1)),"");
  item direct;
  // Numeric Funkslinging pairs are not a number with punctuation stripped.
  boolean pair=create_matcher("^[0-9]+\\s*,\\s*[0-9]+$",body).find();
  if (!pair && body!="") direct=to_item(body);
  if (direct!=$item[none]) result.uses[direct]+=1;
  else {
   string [int] parts=body.split_string(",");
   if (count(parts)!=2) { result.valid=false; return result; }
   foreach j, part in parts {
    item it=to_item(replace_all(create_matcher("^\\s+|\\s+$",part),""));
    if (it==$item[none]) { result.valid=false; return result; }
    result.uses[it]+=1;
   }
  }
 }
 return result;
}

// True when the game keeps the item after an ordinary use. The listed items are
// marked single-use ("usable") in KoLmafia's data/items.txt, but the game keeps
// them and limits them to one use a day. Add an item only when both hold:
//  - KoLmafia's own use handler (UseItemRequest) never removes it, and
//  - session logs show repeated daily uses with no new copy in between.
// Checked for both items (#112): the r29508 handler, and Tquilla's logs from
// 2026-11-21 to 12-23. r29557 still marks them "usable".
boolean smmItemKeptOnUse(item it) {
 return it!=$item[none] && (it.reusable || $items[meatball machine,portable steam unit] contains it);
}

// KoLmafia keeps reusable and combat_reusable as separate item attributes.
// Either kind leaves its copy in inventory after a combat use (seal tooth).
boolean smmMuseumMacroToolReusable(item it) {
 return it!=$item[none] && (smmItemKeptOnUse(it) || it.combat_reusable);
}

boolean smmMuseumMacroReady(SmmMuseumMacroUse use,int [item] physical,int [item] spare,boolean [item] reusable) {
 if (!use.valid) return false;
 foreach it, quantity in use.uses {
  if (reusable[it]) { if (physical[it]<1) return false; continue; }
  if (quantity>max(0,spare[it]) || (use.repeats && spare[it]<physical[it])) return false;
 }
 return true;
}
string kForceDressupKey = "_smm.DressupForce";
string kDressupLocationKey = "_smm.DressupLocation";
string kDressupSelectorKey = "_smm.DressupSelector";
string kDressupFamiliarSelectorKey = "_smm.DressupFamiliarSelector";
string kDressupMaxStringKey = "_smm.DressupMaxString";
string kDressupLastFullMaxStringKey = "_smm.DressupLastFullMaxString";
string kDressupTweakStringKey = "_smm.DressupTweakString";
string kDressupSavedEquipSetKey = "smm.DressupSavedEquipSet";

string kCheckForLastSausageGoblinKey = "smm.CheckForLastSausageGoblin";

string kAgoraProgressKey = "smm.AgoraProgress";
string kSentientATMProgressKey = "smm.SentientATMProgress";
string kSmutOrcPervertProgressKey = "smm.SmutOrcPervertProgress";
string kLastSmutOrcPervertTurnsSpentKey = "smm.LastSmutOrcPervertTurnsSpent";

string kSpaceJellyfishDeepSauceCollectedKey = "_smm.SpaceJellyfishDeepSauceCollected";


// number of seconds between refreshing and restocking the store
int gkSecondsPerHour = 60 * 60;
int gkSecondsPerDay = gkSecondsPerHour * 24;
int gkStoreHeartbeat = 2 * gkSecondsPerHour * 1000; // 2 hr in milliseconds

int kCocoonHealing = 1000;

int kSausagesToGet = 11; // after this, the kramco grinder becomes low-priority equipment
int kSausagesToEat = 23;
int kMaxSausagesToEat = 23;


int kDreadsylvaniaCompleteTurns = 3000;
int kHobopolisCompleteTurns = 5000;
int kHobopolisTownCenterCompleteTurns = 2000;
int kHobopolisOutskirtsCompleteTurns = 500;


location [string, int] kAutumnatonUpgradeLocations = {
	"base_blackhat" : {$location[The Spooky Forest], $location[The Sleazy Back Alley], $location[8-Bit Realm], },
	"rightarm1" : {$location[The Old Landfill], $location[The Overgrown Lot], $location[Whitey's Grove], $location[The Goatlet], },
	"periscope" : {$location[Sonofa Beach], $location[The Hole in the Sky], $location[The Penultimate Fantasy Airship], $location[The Oasis], $location[McMillicancuddy's Granary], },
	"leftarm1" : {$location[The Haunted Pantry], },
	"rightleg1" : {$location[The Haunted Kitchen], $location[The Haunted Library], $location[A Barroom Brawl], $location[The Skeleton Store], $location[Gingerbread Industrial Zone], },
	"radardish" : {$location[The Red Zeppelin], $location[The Castle in the Clouds in the Sky (Top Floor)], },
	"leftleg1" : {$location[Noob Cave], $location[Cobb's Knob Barracks], $location[Cobb's Knob Kitchens], $location[The Haiku Dungeon], $location[The Batrat and Ratbat Burrow], $location[The Beanbat Chamber], },
	"cowcatcher" : {$location[The Daily Dungeon], $location[The Enormous Greater-Than Sign], $location[The Dungeons of Doom], $location[Itznotyerzitz Mine], $location[The Defiled Nook], $location[The Defiled Cranny], $location[The Defiled Alcove], $location[The Defiled Niche], },
	"dualexhaust" : {$location[The Castle in the Clouds in the Sky (Basement)], $location[The Haunted Boiler Room], $location[The Haunted Wine Cellar], $location[The Haunted Laundry Room], $location[The Upper Chamber], $location[The Middle Chamber], },
};

string [] kAutumnatonDesiredUpgrades = {"rightleg1", "leftleg1", "leftarm1", "rightarm1", "radardish", "periscope", "cowcatcher", };



int [string] kQualityStringToPerAdventureMap = {
	"crappy" : 1,
	"decent" : 2,
	"good" : 3,
	"awesome" : 4,
	"EPIC" : 5,
};



string [int] rave_combo_map = {
	1 : "item", // +30% aka Rave Concentration
	2 : "meat", // +50% aka Rave Nirvana
	3 : "knockout", // 3-rd stun + DOT
	4 : "bleeding",
	5 : "steal",
	6 : "stats"
};



location [] kDreadLocs = {
	$location[Dreadsylvanian Woods],
	$location[Dreadsylvanian Village],
	$location[Dreadsylvanian Castle]
};

location [] kHoboLos = {
	$location[A Maze of Sewer Tunnels],
	$location[Burnbarrel Blvd.],
	$location[Exposure Esplanade],
	$location[Hobopolis Town Square],
	$location[The Ancient Hobo Burial Ground],
	$location[The Heap],
	$location[The Purple Light District]
};

location [string] kEndGameNameToLocationMap = {
	"Sewers" : $location[A Maze of Sewer Tunnels],
	"Town Square" : $location[Hobopolis Town Square],
	"Burnbarrel Blvd." : $location[Burnbarrel Blvd.],
	"Exposure Esplanade" : $location[Exposure Esplanade],
	"The Heap" : $location[The Heap],
	"The Ancient Hobo Burial Ground" : $location[The Ancient Hobo Burial Ground],
	"The Purple Light District" : $location[The Purple Light District]
};



skill [] BloodySkillsArray = {
	$skill[Blood Frenzy],
	$skill[Blood Bond],
	$skill[Blood Bubble]
};



monster [location] kTargetableMonstersMap = {
	$location[The Goatlet] : $monster[dairy goat],
	$location[The Fungal Nethers] : $monster[angry mushroom guy]
};



effect [] kDrivingStyles = {
	$effect[Driving Obnoxiously],
	$effect[Driving Stealthily],
	$effect[Driving Wastefully],
	$effect[Driving Safely],
	$effect[Driving Recklessly],
	$effect[Driving Intimidatingly],
	$effect[Driving Quickly],
	$effect[Driving Observantly],
	$effect[Driving Waterproofly]
};



// in order of to-get
location [string] kLatteLocations = {
	// the ones we want
	"carrot" : $location[The Dire Warren], // +20% Items from Monsters
	"cajun" : $location[The Black Forest], // +40% Meat from Monsters
	"rawhide" : $location[The Spooky Forest], // +5 to Familiar Weight
	"guarna" : $location[The Bat Hole Entrance], // +4 Adventures Per Day

	// useful
	"hellion" : $location[The Dark Neck of the Woods], // +6 PvP Fights Per Day
	"fresh grass" : $location[The Hidden Park], // +3 Stats Per Fight
	"lizard" : $location[The Arid, Extra-Dry Desert], // lizard milk -- Regenerate 5-15 MP per Adventure?
	"vitamin" : $location[The Dark Elbow of the Woods], // +3 Familiar Experience Per Combat
	"ink" : $location[The Haunted Library], // -10% Combat Frequency
	"wing" : $location[The Dark Heart of the Woods], // hot wing -- +10% Combat Frequency

	// not so useful -- in alphabetical order
	"ancient spice" : $location[The Mouldering Mansion], // +50 spooky dmg -- not unlocked by default
	"asp venom" : $location[The Middle Chamber], // +25 weapon dmg
	"basil" : $location[The Overgrown Lot], // 5hp/adv regen
	"Belgian Vanilla" : $location[Whitey's Grove], // all stats +20%
	"blue chalks" : $location[The Haunted Billiards Room], // +25 cold dmg
	"bug-thistle" : $location[The Bugbear Pen], // +20 mys -- not unlocked by default
	"butternut" : $location[Madness Bakery], // +10 spell dmg
	"carrrdamom" : $location[Barrrney's Barrr], // 5mp/adv regen
	"chili seeds" : $location[The Haunted Kitchen], // +3 hot res
	"clove" : $location[The Sleazy Back Alley], // +3 stench res
	"coal" : $location[The Haunted Boiler Room], // +25 hot dmg
	"cocoa powder" : $location[The Icy Peak], // +3 cold res
	"diet soda" : $location[The Cola Wars Battlefield], // The Cola Wars Battlefield, +50 init -- not unlocked by default
	"Dwarf Cream" : $location[Itznotyerzitz Mine], // +30 mus
	"Dyspepsi" : $location[Cola Wars Battlefield (Dyspepsi Uniform)], // The Cola Wars Battlefield, +25 init -- not unlocked by default
	"filth milk" : $location[The Feeding Chamber], // +20 dr
	"fungus" : $location[The Fungal Nethers], // +30 max mp
	"grave mold" : $location[The Unquiet Garves], // +20 spooky dmg
	"greek spice" : $location[The Orcish Frat House], // Frat/Undisguised, +25 sleaze dmg
	"grobold rum" : $location[The Old Rubee Mine], // +25 sleaze dmg -- not unlocked by default
	"gunpowder" : $location[1st Floor, Shiawase-Mitsuhama Building], // +50 weapon dmg -- not unlocked by default
	"Health Potion" : $location[The Daily Dungeon], // 15hp/adv regen
	"hobo spices" : $location[Hobopolis Town Square], // +50 da
	"hot sausage" : $location[Cobb's Knob Barracks], // +50% mus
	"kombucha" : $location[The Hippy Camp], // Hippy/Undisguised, +25 stench dmg
	"Lihc saliva" : $location[The Defiled Niche], // +25 spooky dmg
	"Macaroni" : $location[The Haunted Pantry], // +20 max hp
	"mega sausage" : $location[Cobb's Knob Laboratory], // +50 mox
	"motor oil" : $location[The Old Landfill], // +20 sleaze dmg
	"MSG" : $location[The Briniest Deepests], //
	"norwhal milk" : $location[The Ice Hole], // +200% max hp -- not unlocked by default
	"oil paint" : $location[The Haunted Gallery], // +5 pris dmg
	"paradise milk" : $location[The Stately Pleasure Dome], // +20 all stat -- not unlocked by default
	"rock salt" : $location[The Brinier Deepers], // +10% crit
	"salt" : $location[The Briny Deeps], // +5% crit
	"sandalwood" : $location[Noob Cave], // +5 all stats
	"sausage" : $location[Cobb's Knob Kitchens], // +50% mys
	"space pumpkin" : $location[The Hole in the Sky], // +10 all stats
	"spaghetti squash" : $location[The Copperhead Club], // +20 spell dmg
	"teeth" : $location[The VERY Unquiet Garves], // +25 spooky dmg, +25 weapon dmg
	"white flour" : $location[The Road to the White Citadel], // +3 sleaze res
	"squamous salt" : $location[The Caliginous Abyss], // +3 spooky res
};



item [phylum] kRobortenderStrongBooze = {
	$phylum[bug] : $item[eighth plague],
	$phylum[constellation] : $item[single entendre],
	$phylum[demon] : $item[reverse Tantalus],
	$phylum[elemental] : $item[elemental caipiroska],
	$phylum[elf] : $item[Feliz Navidad],
	$phylum[fish] : $item[Bloody Nora],
	$phylum[goblin] : $item[moreltini],
	$phylum[hippy] : $item[hell in a bucket],
	$phylum[hobo] : $item[Newark],
	$phylum[horror] : $item[R'lyeh],
	$phylum[humanoid] : $item[Gnollish sangria],
	$phylum[mer-kin] : $item[vodka barracuda],
	$phylum[orc] : $item[Mysterious Island iced tea],
	$phylum[penguin] : $item[drive-by shooting],
	$phylum[pirate] : $item[gunner's daughter],
	$phylum[plant] : $item[dirt julep],
	$phylum[slime] : $item[Simepore slime],
	$phylum[weird] : $item[Phil Collins],
};



item [stat] kStatToDivineCombatItemMap = {
	$stat[muscle] : $item[divine noisemaker],
	$stat[mysticality] : $item[divine can of silly string],
	$stat[moxie] : $item[divine blowout],
};



boolean kAbortOnCounter = true;
boolean kDontAbort = false;



// -------------------------------------
// PREFERENCE COVER METHODS
// -------------------------------------

boolean freeWanderingMonstersOnly() {
	return to_boolean(get_property("smm.FreeWanderingMonstersOnly"));
}



// -------------------------------------
// CODE UTILITIES
// -------------------------------------

int smm_abs(int val) {
	if (val < 0)
		return -val;
	else
		return val;
}



// returns the number of the given string is in the name of the given equipment
// useful for PVP ASCII-7 of the moment
int count_string(string testString, string countMe) {
	int rval;
	for i from 0 to length(testString) - 1 {
		string aChar = char_at(testString, i);
		if (aChar == countMe)
			rval++;
	}
	return rval;
}


// conditional print
void cprint(boolean condition, string toPrint, string colour) {
	if (condition)
		print(toPrint, colour);
}

void cprint(boolean condition, string toPrint) {
	cprint(condition, toPrint, "");
}



// returns a new array composed of the given array minus the first item
string [int] cdr(string [int] anArray) {
	string [int] newArray;

	if (count(anArray) == 1) return newArray;

	for i from 1 to count(anArray) - 1 {
		newArray[i-1] = anArray[i];
	}

	return newArray;
}



// strip the given characters off the beginning and end of the given string and return the resulting string
string strip(string stripString, string charsToStrip) {
	if (stripString == "") return "";

	int stripIndexStart = 0;
	for i from 0 to length(stripString) - 1 {
		string aChar = char_at(stripString, i);
		if (charsToStrip.contains_text(aChar))
			stripIndexStart = i + 1;
		else
			break;
	}

	int stripIndexEnd = length(stripString);
	if (stripIndexStart == stripIndexEnd)
		return "";

	for i from length(stripString) - 1 to stripIndexStart {
		string aChar = char_at(stripString, i);
		if (charsToStrip.contains_text(aChar))
			stripIndexEnd = i;
		else
			break;
	}

	return substring(stripString, stripIndexStart, stripIndexEnd);
}

string strip(string stripString) {
	return strip(stripString, " ");
}



// joins the strings in an array
string joinString(string [] anArray, string midString) {
	string rval;
	foreach idx, aString in anArray {
		if (rval != "") rval += midString;
		rval += aString;
	}
	return rval;
}


// appends a string to another, inserting the given string between if both strings are non-empty
string joinString(string baseString, string stringToAppend, string joinString) {
	string rval = baseString;
	if (baseString != "" && stringToAppend != "") rval += joinString;
	return rval += stringToAppend;
}


// appends a string to another, inserting a comma and space between if both strings are non-empty
string maxStringAppend(string maxString, string stringToAppend) {
	return maxString.joinString(stringToAppend, ", ");
}



// this set of functions all return true if the test thing is in the given array
boolean arrayContains(string [] array, string test) {
	foreach aThing in array {
		if (array[aThing] == test)
			return true;
	}
	return false;
}

boolean arrayContains(skill [] array, skill test) {
	foreach aThing in array {
		if (array[aThing] == test)
			return true;
	}
	return false;
}

// returns true if the test monster is in the given array
boolean arrayContains(monster [] array, monster test) {
	foreach aMonster in array {
		if (array[aMonster] == test)
			return true;
	}
	return false;
}

boolean arrayContains(PrioritySkillRecord [] array, PrioritySkillRecord test) {
	foreach idx, psr in array {
		if (psr.theSkill == test.theSkill && psr.theItem == test.theItem)
			return true;
	}
	return false;
}

boolean arrayContains(PriorityRecord [] array, PriorityRecord test) {
	foreach idx, psr in array {
		if (psr.cliExecuteString == test.cliExecuteString && psr.customCombatString == test.customCombatString && psr.maximizeString == test.maximizeString)
			return true;
	}
	return false;
}



// cribbed from bastille.ash
void arrayAppend(int [int] list, int entry) {
	int position = list.count();
	while (list contains position)
		position += 1;
	list[position] = entry;
}



// -------------------------------------
// KOL UTILITIES
// -------------------------------------


// cover method for my_name()
// also useful to correct KoLmafia bug in my_name() changing capitalization
boolean isMe(string name) {
	return my_name().to_lower_case() == name.to_lower_case();
}



boolean restoreAllMP() {
	return smmRestoreMP(smmRecoveryState().maxmp);
}



void timeToRollover() {
	print("You have "+(23 - (gametime_to_int() / (86400000 / 24)))+":"+(59 - ((gametime_to_int() / (86400000 / 1440)) % 60))+" left until rollover begins.");
}

int minutesToRollover() {
	int msPerDay = 1000 * 60 * 60 * 24;
	return (msPerDay - gametime_to_int()) / (1000 * 60);
}



boolean inCombat() {
// 	return current_round() != 0 && monster_hp() > 0 && my_hp() > 0;
	return current_round() != 0;
}



string element_color(element anElement) {
	switch (anElement) {
		case $element[none]:   return "";
		case $element[cold]:   return "blue";
		case $element[spooky]: return "grey";
		case $element[hot]:    return "red";
		case $element[stench]: return "green";
		case $element[sleaze]: return "purple";
	}
	abort("element_color: should never get here, passed element: " + anElement);
	return "";
}



boolean [element] weak_elements(element anElement) {
	switch (anElement) {
		case $element[cold]:   return $elements[spooky, hot];
		case $element[spooky]: return $elements[hot, stench];
		case $element[hot]:    return $elements[stench, sleaze];
		case $element[stench]: return $elements[sleaze, cold];
		case $element[sleaze]: return $elements[cold, spooky];
	}
	return $elements[none];
}



float bestElementalResistance(monster foe) {
	float rval;
	foreach ele in $elements[] {
		float val = elemental_resistance(ele);
		if (val > rval)
			rval = val;
	}
	return rval;
}



void saveProperty(string property) {
	set_property("_smm.Backup_" + property, get_property(property));
}

void saveAndSetProperty(string property, string value) {
	saveProperty(property);
	set_property(property, value);
}

void restoreSavedProperty(string property) {
	string savedPropertyKey = "_smm.Backup_" + property;
	if (property_exists(savedPropertyKey))
		set_property(property, get_property(savedPropertyKey));
}

boolean haveSavedProperty(string property) {
	return property_exists("_smm.Backup_" + property);
}

void deleteSavedProperty(string property) {
	remove_property("_smm.Backup_" + property);
}



boolean isRegularClass() {
	return my_class() == $class[Seal Clubber]
		|| my_class() == $class[Turtle Tamer]
		|| my_class() == $class[Pastamancer]
		|| my_class() == $class[Sauceror]
		|| my_class() == $class[Disco Bandit]
		|| my_class() == $class[Accordion Thief];
}



boolean isLucky() {
	return have_effect($effect[Lucky!]) > 0;
}



string statAbbr(stat aStat) {
	if (aStat == $stat[muscle]) return "mus";
	if (aStat == $stat[mysticality]) return "mys";
	if (aStat == $stat[moxie]) return "mox";
	assert(false, "not a valid stat??");
	return "should never get here"; // parser requires this
}



boolean uneffect(effect anEffect) {
	return cli_execute("uneffect " + anEffect);
}

boolean uneffect(skill aSkill) {
	return uneffect(to_effect(aSkill));
}



void printProperties() {
	foreach prop in get_all_properties("", false)
		print(prop + ": " + get_property(prop));
}



boolean inRonin() {
	return !can_interact();
}



boolean max_mcd() {
	int maxmcd = 10;
	if (canadia_available())
		maxmcd = 11;
	if (current_mcd() == maxmcd)
		return true;
	return change_mcd(maxmcd);
}

// ease of use alias
boolean mmcd() {
	return max_mcd();
}



float hitPercent(int attack, int defense) {
	// ( (Attack - Defense) / 18 ) * 100 + 50 = Hit%
	float percent = 100.0 * (attack - defense) / 18 + 50.0;
	return max(min(percent, 100), 0);
}



int familiarBaseWeight(familiar fam) {
	return fam==$familiar[none] ? 0 : familiar_weight(fam);
}

int familiarWeight(familiar fam) {
	return fam==$familiar[none] ? 0 : familiarBaseWeight(fam)+weight_adjustment();
}

// Compatibility aliases: the first deliberately measures XP weight, while
// the misspelled historical function estimates weight with current modifiers.
int my_familiar_weight() { return familiarBaseWeight(my_familiar()); }
int familarWeight(familiar fam) { return familiarWeight(fam); }


// returns the largest familiar weight adjustment we could get by dressing in the right clothes
int maxWeightAdjustement() {
	maximize("familiar weight", true);
	return numeric_modifier("Generated:_spec", "Familiar Weight");
}



item [familiar] my_familiars() {
	item [familiar] rval;
	foreach fam in $familiars[] {
		if (have_familiar(fam))
			rval[fam] = familiar_equipped_equipment(fam);
	}
	return rval;
}


item [familiar] all_familiar_equipped_equipment() {
	item [familiar] rval;
	foreach fam in $familiars[] {
		item famee = familiar_equipped_equipment(fam);
		if (have_familiar(fam) && my_familiar() != fam)
			rval[fam] = famee;
	}
	return rval;
}


// returns all equipment equipped by any familiar EXCEPT the one we're using (which is considered
// to be equipped by us and not our familiar)
int [item] all_familiar_equipped_amount() {
	int [item] rval;
	foreach fam in $familiars[] {
		item famee = familiar_equipped_equipment(fam);
		if (have_familiar(fam) && my_familiar() != fam)
			rval[famee] += 1;
	}
	return rval;
}

int familiar_equipped_amount(item anItem) {
	return all_familiar_equipped_amount()[anItem];
}


void printMyFamiliars() {
	foreach fam, it in my_familiars() {
		print(fam + " equipped with: " + it);
	}
}

void printMyFamiliarEquippedEquipment() {
	foreach it, amt in all_familiar_equipped_amount() {
		print(it + " X " + amt);
	}
}



string itemDescription(item anItem) {
	buffer descriptionPage = visit_url("/desc_item.php?whichitem=" + anItem.descid);

	matcher descMatcher = create_matcher("<body>(.*)</body>", to_string(descriptionPage));
	find(descMatcher);
	return group(descMatcher, 1);
}

void print_description(item anItem) {
	print_html(itemDescription(anItem));
}


string effectDescription(effect anEffect) {
	buffer descriptionPage = visit_url("/desc_effect.php?whicheffect=" + anEffect.descid, false, false);

	matcher descMatcher = create_matcher("<div id=\"description\">(.*)</div>", to_string(descriptionPage));
	find(descMatcher);
	return group(descMatcher, 1);
}

void printEffectDescription(effect anEffect) {
	print_html(effectDescription(anEffect));
	print_html("");
}


string skillDescription(skill aSkill) {
	return effectDescription(to_effect(aSkill));
}

void printSkillDescription(skill aSkill) {
	print_html(skillDescription(aSkill));
}



int poolSkill() {
	int luckSkillGains = 10; // from lucky adventures / semi-rares
	int skillGainsThisAscension = "poolSkill".get_property().to_int();
	int skillGainsFromBooze = my_inebriety() <= 10 ? my_inebriety() : 10 - (2 * my_inebriety());
	return luckSkillGains + skillGainsThisAscension + skillGainsFromBooze;
}



// returns the number of free crafting turns are available
// types: all, food, drink, meat, food-only, drink-only, meat-only, universal (meaning NOT food-only or drink-only)
int availableFreeCraftTurns(string type) {
	// KoLmafia's own counts know which sources are owned and allowed.
	// free_crafts() is universal. In r29462 free_cooks(), free_mixes() and
	// free_smiths() count only their own kind's sources (ConcoctionDatabase
	// getFreeCookingTurns etc. do not add getFreeCraftingTurns), so nothing
	// is counted twice.
	int universalFreeCraftingTurns = free_crafts();
	int foodOnlyFreeCraftingTurns = free_cooks();
	int drinkOnlyFreeCraftingTurns = free_mixes();
	int meatOnlyFreeCraftingTurns = free_smiths();

	if (type == "food-only") return foodOnlyFreeCraftingTurns;
	if (type == "drink-only") return drinkOnlyFreeCraftingTurns;
	if (type == "paste-only") return meatOnlyFreeCraftingTurns;

	if (type == "universal") return universalFreeCraftingTurns;

	if (type == "food") return universalFreeCraftingTurns + foodOnlyFreeCraftingTurns;
	if (type == "drink") return universalFreeCraftingTurns + drinkOnlyFreeCraftingTurns;
	if (type == "paste") return universalFreeCraftingTurns + meatOnlyFreeCraftingTurns;

	assert(type == "all", "unknown type: " + type);
	return universalFreeCraftingTurns + foodOnlyFreeCraftingTurns + drinkOnlyFreeCraftingTurns + meatOnlyFreeCraftingTurns;
}



int total_meat() {
	return my_meat() + my_closet_meat() + my_storage_meat();
}



void refreshMallPrice(item it) {
	assert(buy(it, 1, 1) == 0, "refreshMallPrice: we actually bought something for 1 meat??");
}


// returns the mall_price or the historical_price if the historical_age is less than age
int get_price(item itm, float age) {
	if (historical_age(itm) < age) return historical_price(itm);
	return mall_price(itm);
}


int current_price_helper(item anItem, boolean historicalFirst) {
	int buyPrice = 0;

	// FIRST, figure out the mall price
	if (historicalFirst && historical_age(anItem) < 7.0)
		buyPrice = historical_price(anItem);
// 	print(anItem + " historical price: " + buyPrice + " @ " + historical_age(anItem) + " historicalFirst: " + historicalFirst);

	if (buyPrice < 1) // we didn't ask for historical first or we didn't get it
		buyPrice = mall_price(anItem);

	if (buyPrice < 1 && !historicalFirst) // if we didn't try historical prices first, and we didn't get a price from mall_price, try the historical_price now
		buyPrice = historical_price(anItem);

	// SECOND, if we're selling it for cheaper than the mall price, the "cost" of that item is our shop price
	int shopPrice = shop_price(anItem);
	if (shopPrice != 999999999 && shopPrice > 0 && (shopPrice < buyPrice || buyPrice < 1))
		buyPrice = shopPrice;

	// LAST, if we can buy it from an NPC for cheaper, use that price instead
	int npcPrice = npc_price(anItem);
	if (npcPrice != 0 && (buyPrice < 1 || npcPrice < buyPrice))
		buyPrice = npcPrice;

	return buyPrice;
}

// Returns the cheapest cost to purchase anItem from the mall or npc, or 0 if the items is not CURRENTLY purchasable.
// Checks the mall_price and then historical_price if mall_price returns 0 for some reason (which it sometimes does)
// See cheapest_price (below) for a function that returns a best guess at a price if the item isn't currently available for purchase
int current_price(item anItem) {
	return current_price_helper(anItem, false);
}

// like current_price, but checks historical price first and only if the historical price is 0 does it check mall price
int current_historical_price(item anItem) {
	return current_price_helper(anItem, true);
}


// Returns the cheapest cost to purchase anItem. Items that can't be bought (untradeable, no listings)
// are valued by smmValue.ash from what they are made of or turn into (FantasyRealm mead = 100 Rubees),
// with a default of 2 times the autosell price if nothing else can be determined.
// (Stuff sold by NPCs that are guild-specific and in a different guild are examples of items that this would be useful for.)
int cheapest_price(item anItem) {
	int buyPrice = current_price(anItem);

	if (buyPrice == 0) {
		SmmValue derived = smmValueOf(anItem);
		if (derived.known && derived.method != "autosell")
			buyPrice = round(derived.value);
	}

	// if we're using the autosell price, it's because we're out of other options, not because it's cheaper
	if (buyPrice == 0)
		buyPrice = 2 * autosell_price(anItem);

	return buyPrice;
}


// Returns the cheapest cost to purchase anItem from the mall, or 0 if the items is not purchasable.
int [item] cheapest_prices(boolean [item] items) {
	int [item] rval;

	mall_prices(items); // a more efficient way of getting all the mall prices ...

	foreach it in items
		rval[it] = cheapest_price(it); // ... but we want the cheapest price available

	return rval;
}


// refreshes the mall price, then returns mall_price without our own shop items interfering with the price
// WARNING: might be lots of server hits, so want to limit usage. Try historical_age(it) < gkStoreHeartbeat
int realMallPrice(item it) {
	if (historical_age(it) > gkStoreHeartbeat)
		refreshMallPrice(it);
	int rval = current_price(it);
	int price = shop_price(it);
	if (price > 100 && (rval >= price || rval < 100)) {
		int stock = shop_amount(it);
		int limit = shop_limit(it);
		take_shop(it);
		refreshMallPrice(it); // this is, apparently, the way to refresh the price
		rval = current_price(it); // even after all this, mall_price might return -1
		put_shop(price, limit, stock, it);
	}
	assert(rval >= 100, "mall prices are all 100 or above, we got " + rval + " for " + it);
	return rval;
}



boolean isCraftable(item anItem) {
	return count(get_ingredients(anItem)) > 0;
}


// returns the number of craftable we can make given the current availability of mats (including if it is purchase-able)
int craftable_amount(item craftable, boolean buyMats) {
	int rval = kMaxInt;
	assert(isCraftable(craftable), "craftable_amount: " + craftable + " is not craftable");
	foreach mat, amt in get_ingredients(craftable) {
		int avail;
		if (buyMats && current_historical_price(mat) > 0)
			avail = kMaxInt;
		else
			avail = available_amount(mat);

		// causes a stack overflow
// 		if (isCraftable(mat))
// 			avail = craftable_amount(mat, buyMats);

		rval = min(rval, avail);
		if (rval <= 0)
			return 0;
	}

	return rval;
}

boolean have_mats(item craftable, int needed) {
	assert(isCraftable(craftable), "have_mats: " + craftable + " is not craftable");
	return craftable_amount(craftable, false) >= needed;
}

boolean have_mats(item craftable) {
	return have_mats(craftable, 1);
}



string cchIndent(int level) {
	string rval;
	int times = level;
	while (times > 0) {
		rval += "+";
		times--;
	}
	return rval;
}

// Returns the cost to acquire a new anItem, either by buying the item or by crafting it if that's cheaper.
// Throws if anItem is neither craftable nor purchasable.
// Recursively determines the cost to purchase or buy of each ingredient, ultimately
// returning the cheapest possible cost to acquire anItem
int acquireCostHelper(item anItem, int [item] costs, boolean historicalPrice, boolean printReceipt, int amtToAcquire, int level) {
	int costToPurchase = historicalPrice ? current_historical_price(anItem) : current_price(anItem);
	int costToCraft;

	int cheapestAcquireCost;
	int craftingTurns;
	int acquireCostWithTurnsIncluded;
	string isCraftableString;
	string isPurchasableString;

	// if we don't have the cost cached, compute it
	if ( ! (costs contains anItem)) {
		costs[anItem] = costToPurchase;

		if (isCraftable(anItem))
			foreach ingred, amt in get_ingredients(anItem)
				costToCraft += acquireCostHelper(ingred, costs, historicalPrice, printReceipt, amtToAcquire * amt, level + 1);

		if (costToCraft > 0 && (costToCraft < costToPurchase || costToPurchase == 0))
			costs[anItem] = costToCraft;

		// ASSUMES that craftingTurns > 1 means there are ingredients that require turns to craft, i.e. only 1 turn max at the current level
		cheapestAcquireCost = costs[anItem];
		craftingTurns = creatable_turns(anItem, amtToAcquire, false);
		acquireCostWithTurnsIncluded = cheapestAcquireCost + (craftingTurns > 0 ? kTurnValue : 0);
	} else {
		// ASSUMES that craftingTurns > 1 means there are ingredients that require turns to craft, i.e. only 1 turn max at the current level
		// the cost of crafting turns is already included in the cached value, so back it out for detailed printing below
		cheapestAcquireCost = costs[anItem];
		craftingTurns = creatable_turns(anItem, amtToAcquire, false);
		acquireCostWithTurnsIncluded = cheapestAcquireCost;
		cheapestAcquireCost -= (craftingTurns > 0 ? kTurnValue : 0);
	}

	isCraftableString = (isCraftable(anItem) && cheapestAcquireCost != costToPurchase) ? ", craftable@" + cheapestAcquireCost : "";
	isCraftableString += (craftingTurns > 0 && cheapestAcquireCost != costToPurchase) ? ", taking a turn to craft @ " + kTurnValue + ", TOTAL: " + acquireCostWithTurnsIncluded : "";
	isPurchasableString = costToPurchase > 0 ? ", purchasable@" + costToPurchase : "";

	if (level == 0)
		cprint(printReceipt, cchIndent(level) + anItem + isCraftableString + isPurchasableString);
	else
		cprint(printReceipt, cchIndent(level) + amtToAcquire + "X " + anItem + isCraftableString + isPurchasableString);

	return acquireCostWithTurnsIncluded * amtToAcquire;
}

int acquireCost(item anItem, boolean printReceipt) {
	return acquireCostHelper(anItem, int [item] {}, false, printReceipt, 1, 0);
}

int acquireCost(item anItem) {
	return acquireCostHelper(anItem, int [item] {}, false, true, 1, 0);
}

int acquireCostHistorical(item anItem, boolean printReceipt) {
	return acquireCostHelper(anItem, int [item] {}, true, printReceipt, 1, 0);
}

int acquireCostHistorical(item anItem) {
	return acquireCostHelper(anItem, int [item] {}, true, true, 1, 0);
}


int arbitrageProfit(item it) {
	return current_price(it) - acquireCost(it, false);
}

int historicalArbitrageProfit(item it) {
	return current_historical_price(it) - acquireCostHistorical(it, false);
}


// attempts to put target amount of NEW anItem in your inventory, i.e. items that were either newly crafted or newly purchased.
// attempts to determine if crafting or buying is cheaper and use the cheaper option preferentially.
// returns amount of newly acquired anItems
int newAcquire(item anItem, int target, int priceLimit) {
	assert(anItem != $item[none], "newAcquire: invalid item: " + anItem);
	assert(target > 0, "newAcquire: invalid target number: " + target + " for item " + anItem);
	// The cooperative policy permits an explicit finished-item purchase only;
	// recursive sourcing, recipe fees and paid creation need separate models.
	if (smmAcquisitionBuyAdapter!="") return smmAcquisitionBuy(target,anItem,max(0,priceLimit));
	print("newly acquire " + target + "X " + anItem + " @ not more than " + priceLimit, "green");

	float kSlop = 1.05;

	int equippedAmount = equipped_amount(anItem);
	int familiarEquippedAmount = familiar_equipped_amount(anItem); // familiars holding the equipment but NOT our current familiar, which will be caught by equippedAmount
	int invAmount = item_amount(anItem);
	int storageAmount = storage_amount(anItem);
	int closetAmount = closet_amount(anItem);
	int displayAmount = display_amount(anItem);
	int shopAmount = shop_amount(anItem);
	int availableAmount = equippedAmount + familiarEquippedAmount + invAmount + storageAmount + closetAmount;
	int total = equippedAmount + familiarEquippedAmount + invAmount + storageAmount + closetAmount + displayAmount + shopAmount;

	int needed = target;
	int startAmount = invAmount;
	int acquireCost = acquireCost(anItem, false);
	int craftingTurns = creatable_turns(anItem, needed, true);
	int buyPrice = current_price(anItem);
	int startMeat = my_meat();

	// MAIN LOOP, try several times to acquire the item
	int tries = 3;
	int acquiredThisPass;
	repeat {
		int iterationStartAmount = invAmount;
		acquiredThisPass = 0;

		// CRAFT/CREATE the item
		if (needed > 0 && isCraftable(anItem)
			&& acquireCost > 0 && acquireCost <= priceLimit && acquireCost != buyPrice
		    && ((acquireCost * 0.9) < buyPrice || buyPrice == 0)) { // craft unless it is at least 10% cheaper to buy
			print("trying to craft remaining " + needed + ", as it is cheaper (" + acquireCost + ") than purchasing @ " + buyPrice);

			int craftableComponents = needed; // the number we can make this time around
			foreach ingred, amt in get_ingredients(anItem) {
				acquiredThisPass = newAcquire(ingred, amt * craftableComponents, current_price(ingred));
				craftableComponents = min(craftableComponents, acquiredThisPass / amt);
			}

			craftingTurns = creatable_turns(anItem, craftableComponents, false);
			boolean proceed = true;
			if (craftingTurns > 0)
				if (!smmUtilsConfirm("Will spend " + craftingTurns + " turns crafting " + craftableComponents + "X " + anItem
					+ ", we have " + availableFreeCraftTurns("all") + " turns of free crafting available. Proceed?", true))
					break;

			acquiredThisPass = 0;
			int innerTries = craftableComponents + 3;
			while (acquiredThisPass < craftableComponents && needed > 0 && innerTries > 0) {
				invAmount = item_amount(anItem);

				boolean sexy = museumSafeCreate(craftableComponents, anItem);
				if (!sexy) cli_execute("refresh inv"); // weird things happen when it fails

				acquiredThisPass += item_amount(anItem) - invAmount;
				invAmount = item_amount(anItem);
				needed = target - (invAmount - startAmount);

				if (acquiredThisPass <= 0) break;
				innerTries--;
			}

			invAmount = item_amount(anItem);
			acquiredThisPass = invAmount - iterationStartAmount;
			needed = target - (invAmount - startAmount);
			buyPrice = current_price(anItem);
			acquireCost = acquireCost(anItem, false);
		}

		// BUY the item
		if (needed > 0 && buyPrice > 0 && buyPrice <= priceLimit) {
			//print("trying to buy remaining " + needed + " @ " + buyPrice + ", already considered crafting @ " + acquireCost);
			// BUY
			if (needed > 0)
				smmAcquisitionBuy(needed, anItem, priceLimit * kSlop);

			invAmount = item_amount(anItem);
			acquiredThisPass = invAmount - startAmount;
			needed = target - acquiredThisPass;
			buyPrice = current_price(anItem);
			acquireCost = acquireCost(anItem, false);
		}

		tries--;
	} until (needed == 0 || tries <= 0 || acquiredThisPass <= 0);
	int acquired = invAmount - startAmount;
	assert(tries > -1, "newAcquire " + anItem + ": only acquired: " + acquired + " (target: " + target + ") -- ran out of tries!");

	invAmount = item_amount(anItem);
	int meatCost = startMeat - my_meat();
	print("newly acquired " + acquired + " " + anItem + " @ " + (acquired > 0 ? to_string(meatCost / acquired) : "not acquired!") + (acquired > 1 ? ", total meat cost: " + meatCost : ""), "green");
	return acquired;
}


// attempts to put target amount of anItem in your inventory.
// if target is less than the number of currently equipped items, will count your equipped items as your inventory
// (differs from retrieve_item in this respect -- useful when acquiring items for equipping)
// if target is more than the number you have equipped, it might end up unequip'ing any items
// you DO have equipped, though other avenues will be pursued first

// checks inventory and equipped items
// folds
// pulls from closet or storage
// craft or buy (whichever is cheaper with a user confirmation for buying over mafia's preference-set limit)
// finally uses retrieve_item (see Retrieval order in the wiki for more info)), which buys nothing above
// smmAcquisitionStandingCap or the approved cost (5% slop included), and nothing at all when the price is unknown

// attempts to determine if crafting or buying is cheaper and use the cheaper option preferentially.
// differs from retrieve_item in that it crafts or buys depending on price

// returns the number of acquired target items
boolean fullAcquireWithoutConfirmation(int unitCost, int needed, int maxAcquireCost, int unitLimit, int totalLimit) {
	return unitCost>0 && needed>0 && ((unitCost<unitLimit && unitCost.to_float()*needed<totalLimit)
		|| (maxAcquireCost>0 && unitCost<maxAcquireCost));
}

boolean fullAcquireWithoutConfirmation(int unitCost, int needed, int maxAcquireCost) {
	int unitLimit = get_property("smm.fullAcquire.unitLimit")=="" ? 500 : max(0,get_property("smm.fullAcquire.unitLimit").to_int());
	int totalLimit = get_property("smm.fullAcquire.totalLimit")=="" ? 10000 : max(0,get_property("smm.fullAcquire.totalLimit").to_int());
	return fullAcquireWithoutConfirmation(unitCost,needed,maxAcquireCost,unitLimit,totalLimit);
}

int fullAcquire(item anItem, int target, int maxAcquireCost) {
	if (smmAcquisitionBuyAdapter!="") {
		if (item_amount(anItem)+equipped_amount(anItem)+familiar_equipped_amount(anItem)>=target) return target;
		// Owned moves and an explicit deficit buy, with no native fallback.
		int before=item_amount(anItem);
		int needed=max(0,target-before);
		if (needed>0 && closet_amount(anItem)>0) take_closet(min(needed,closet_amount(anItem)),anItem);
		needed=max(0,target-item_amount(anItem));
		if (needed>0 && can_interact() && storage_amount(anItem)>0) take_storage(min(needed,storage_amount(anItem)),anItem);
		needed=max(0,target-item_amount(anItem));
		if (needed>0 && anItem.tradeable) smmAcquisitionBuy(needed,anItem,max(0,maxAcquireCost));
		return min(target,item_amount(anItem));
	}
	float kSlop = 1.05;
	int equippedAmount = equipped_amount(anItem);
	int familiarEquippedAmount = familiar_equipped_amount(anItem); // familiars holding the equipment but NOT our current familiar, which will be caught by equippedAmount
	int invAmount = item_amount(anItem);
	int storageAmount = storage_amount(anItem);
	int closetAmount = closet_amount(anItem);
	int displayAmount = display_amount(anItem);
	int shopAmount = shop_amount(anItem);
	int availableAmount = equippedAmount + familiarEquippedAmount + invAmount + storageAmount + closetAmount;
	int total = equippedAmount + familiarEquippedAmount + invAmount + storageAmount + closetAmount + displayAmount + shopAmount;

	// already have target items in our inventory or equipped?
	if (invAmount + equippedAmount + familiarEquippedAmount >= target)
		return target;

	int needed = target - invAmount;
	int acquireCost = acquireCost(anItem, false);
	int craftingTurns = creatable_turns(anItem, needed, true);
	int buyPrice = mall_price(anItem);

	// FOLD
	if (needed > 0 && count(get_related(anItem, "fold")) > 0 && smmMuseumFoldSourcesSpare(anItem)) {
		boolean success = true;
		int tries = needed + 3;
		while (success && needed > 0 && tries > 0) {
			success = cli_execute("fold " + anItem);
			invAmount = item_amount(anItem);
			needed = target - invAmount;
			tries--;
		}
	}

	// CLOSET
	if (needed > 0 && closetAmount > 0) {
		take_closet(anItem, needed);
		invAmount = item_amount(anItem);
		needed = target - invAmount;
	}

	// STORAGE
	if (needed > 0 && storageAmount > 0) {
		take_storage(anItem, needed);
		invAmount = item_amount(anItem);
		needed = target - invAmount;
	}

	// CRAFT OR PURCHASE
	int acquireCostToUse = maxAcquireCost;
	if (needed > 0 && acquireCost > 0) {
		boolean doit = fullAcquireWithoutConfirmation(acquireCost,needed,maxAcquireCost)
			|| smmUtilsConfirm("Craft or purchase the " + needed + "X " + anItem + " @ " + acquireCost + ", total cost with 5% slop: " + (acquireCost * needed * kSlop) + "?", false);
		if (!doit) return item_amount(anItem);
		acquireCostToUse = max(maxAcquireCost, acquireCost * kSlop); // if the actual cost is higher than maxAcquireCost, we'll get a warning, but if accepted we must use the higher meat cost to actually acquire it!
		if (doit)
			newAcquire(anItem, needed, acquireCostToUse);
		invAmount = item_amount(anItem);
		needed = target - invAmount;
	}

	// try the built-in retrieve_item LAST, as this doesn't check for the cheapest way to acquire before doing it
	// but will buy from coinmasters correctly
	if (needed > 0) {
		smmAcquisitionRetrieveCapped(target, anItem, smmAcquisitionFallbackCap(smmAcquisitionStandingCap(anItem), acquireCostToUse));
		invAmount = item_amount(anItem);
		needed = target - invAmount;
	}

// 	print("target: " + target + " in inv: " + item_amount(anItem) + " acquired: " + acquired);
	return target - needed;
}

int fullAcquire(item anItem, int target) {
	return fullAcquire(anItem, target, 0);
}

// workaround/shortcut for gCLI use
int fa(item anItem, int target) {
	return fullAcquire(anItem, target);
}

// attempts to acquire the given item, possibly pulling or buying the item
int fullAcquire(item anItem) {
	return fullAcquire(anItem, 1);
}



// attempts to acquire a new item unless it costs more than maxCost, in which case use fullAcquire to get one of our own or buy with user approval
int preferNewAcquire(item acquireItem, int targetAmt, int maxCost) {
	int aa = newAcquire(acquireItem, targetAmt, maxCost);
	if (aa < targetAmt) {
		print("WARNING: was not able to newly acquire " + targetAmt + "X" + acquireItem + " at less than " + maxCost, "red");
		aa += fullAcquire(acquireItem, targetAmt - aa, maxCost);
	}
	return aa;
}



// attempts to put an existing item in our inventory, failing that will first attempt to craft from existing mats
// basically a retrieve_item that returns how many it retrieved
int preferExistingAcquire(item acquireItem, int targetAmt, int maxCost) {
	int startingInv = item_amount(acquireItem);

	if (smmAcquisitionRetrieve(targetAmt, acquireItem))
		return targetAmt;

	return item_amount(acquireItem) - startingInv;
}



boolean isFood(item it) {
	return it.fullness > 0;
}

boolean isBooze(item it) { # isDrink
	return it.inebriety > 0;
}

boolean isSpleen(item it) {
	return it.spleen > 0;
}


boolean isPotion(item it) {
    effect potEff = effect_modifier(it, "effect");
    return it.usable && potEff != $effect[none]
        && ! (isFood(it) || isBooze(it) || isSpleen(it));
}



// returns the average number of adventures gained by eating/drinking the given item
float nutrition(item food_booze) {
	matcher aMatcher = create_matcher("([0-9]+)-?([0-9]*)", food_booze.adventures);
	if (!find(aMatcher))
		abort("nutrition: non-food/non-booze -- or at least non-adventure generating: " + food_booze + ", adventures: " + food_booze.adventures);

	string lowString = group(aMatcher, 1);
	string highString = group(aMatcher, 2);
	int low = to_int(lowString);
	int high = to_int(highString);

	if (highString == "" && lowString == 0) // 0 adventures? use a default based on quality
		return kQualityStringToPerAdventureMap[food_booze.quality] * (food_booze.inebriety + food_booze.fullness);
	else if (highString == "")
		return low;
	else // take the average, the default and most usual case
		return (low + high) / 2;
}


boolean isNutritious(item it) {
	return nutrition(it) > 0;
}

boolean [item] nutritiousItems() {
	boolean [item] rval;
	return rval;
}



int turnValue() {
    return "smm.TurnValue".get_property() == "" ? 5000 : get_property("smm.TurnValue").to_int(); // the value of a turn
}


// best food for the current stomach value, based on turn value
item bestFood(boolean useFillerIfRequired) {
    item foodItem = $item[baked veggie ricotta casserole];
    item fillItem = $item[roasted vegetable of Jarlsberg];
    if (! useFillerIfRequired || my_fullness() - fullness_limit() >= foodItem.fullness) {
        return foodItem;
    } else {
        return fillItem;
    }
}


float turnsPerStomach(item stomachItem) {
    return stomachItem.nutrition() / stomachItem.fullness.to_float();
}

// the number of turns generated by the best food
float turnsPerStomach() {
    return turnsPerStomach(bestFood(false));
}


// value of 1 fullness consuming the best food
int stomachValue() {
    return turnsPerStomach() * turnValue();
}


int foodOpportunityCost(item foodItem) {
    return foodItem.fullness * turnsPerStomach(bestFood(false)) * turnValue();
}



item bestDrink(boolean useFillerIfRequired) {
    item drinkItem = $item[perfect dark and stormy];
    item fillItem = $item[splendid martini];
    if (! useFillerIfRequired || my_inebriety() - inebriety_limit() >= drinkItem.inebriety) {
        return drinkItem;
    } else {
        return fillItem;
    }
}


float turnsPerLiver(item liverItem) {
    return liverItem.nutrition() / liverItem.inebriety;
}

// the number of turns generated by the best drink
float turnsPerLiver() {
    return turnsPerLiver(bestDrink(false));
}


// value of 1 inebriety consuming the best drink
int liverValue() {
    return turnsPerLiver() * turnValue();
}


int boozeOpportunityCost(item drinkItem) {
    return drinkItem.inebriety * turnsPerLiver(bestDrink(false)) * turnValue();
}



item bestSpleen(boolean useFillerIfRequired) {
    item spleenItem = $item[grim fairy tale]; // 4 spleen -- OR use prismatic wad @ 3 spleen
    item fillItem = $item[transdermal smoke patch];
    if (! useFillerIfRequired || my_spleen_use() - spleen_limit() >= spleenItem.spleen) {
        return spleenItem;
    } else {
        return fillItem;
    }
}


// returns the opportunity cost of consuming the given item. Opportunity cost is the difference
// between the adv gain of the given item and the adv gain of our default diet multiplied by
// the cost of a turn -- AND might be negative, i.e. there's no cost to doing it, only gain
float turnsPerSpleen(item spleenItem) {
	assert(spleenItem.spleen > 0, "spleen item doesn't take up any spleen?");
	return spleenItem.nutrition() / spleenItem.spleen;
}

float turnsPerSpleen() {
	return turnsPerSpleen(bestSpleen(false));
}


int spleenValue() {
    return turnsPerSpleen() * turnValue();
}


int spleenOpportunityCost(item spleenItem) {
    return spleenItem.spleen * turnsPerSpleen(bestSpleen(false)) * turnValue();
}



// returns the opportunity cost of consuming the given item, which could be 0 if the item is 
// not consumable or is and costs no adventures, or even negative if the item costs little and gives adventures
int opportunityCostToConsume(item toConsume) {
	if (isFood(toConsume)) return foodOpportunityCost(toConsume);
	if (isBooze(toConsume)) return boozeOpportunityCost(toConsume);
	if (isSpleen(toConsume)) return spleenOpportunityCost(toConsume);
	return 0;
}



item [] allOffhand() {
	item [int] sortArray;
	int ctr;
	// marshal the data
	foreach it in $items[] {
		if (it.item_type() == "offhand")
			sortArray[ctr++] = it;
	}
	sort sortArray by -value.current_historical_price();

	foreach idx, it in sortArray {
		string itMod = string_modifier(it, "Modifiers");
		print(it + "@" + it.current_historical_price() + ": " + itMod);
	}
	return sortArray;
}



// assumes potions are items with effects and no fullness or inebriety
item [] allPotions(boolean shouldPrint) {
	item [int] sortArray;
	int ctr;
	// marshal the data
	foreach it in $items[] {
		if (it.isPotion())
			sortArray[ctr++] = it;
	}
	sort sortArray by -value.current_historical_price();

	foreach idx, it in sortArray {
		effect potEff = effect_modifier(it, "effect");
		cprint(shouldPrint, it + ": " + potEff + "@" + it.current_historical_price());
	}
	return sortArray;
}

item [] allPotions() {
    return allPotions(true);
}


// number of accordion thief buffs / effects currently active
int accordionSongsActive() {
	int rval;
	int [effect] currentEffects = my_effects(); // Array of current active effects
	foreach buff in currentEffects {
		skill currentEffect = to_skill(buff);
		if (currentEffect.class == $class[accordion thief] && currentEffect.buff) { // True if AT buff
			rval++;
		}
	}
	return rval;
}



string kTurtleAdventureTurnsKey = "smm.TurtleAdventureTurns";
// best GUESS at when the next turtle adventure will be
int turtleAdventureTurns() {
	if (kTurtleAdventureTurnsKey.get_property() == "")
		return 15;
	else
		return kTurtleAdventureTurnsKey.get_property().to_int();
}



boolean isATSong(skill aSkill)  {
	return aSkill.class == $class[accordion thief] && aSkill.buff;
}

boolean isATSong(effect anEffect)  {
	return isATSong(to_skill(anEffect));
}


int maxAccordionSongs()  {
// 	int maxSongs = boolean_modifier("Four Songs") ? 4 : 3;
	int maxSongs = boolean_modifier("Four Songs") ? 3 : 2;
	int additionalSongs = numeric_modifier("Additional Song");
	return maxSongs + additionalSongs;
}



item [slot] current_equipment() {
	item [slot] rval;

	foreach aSlot in $slots[] {
		item eItem = equipped_item(aSlot);
		if (eItem != $item[none])
			rval[aSlot] = eItem;
	}

	return rval;
}

// prints out all worn equipment
string logEquipmentString(boolean shortForm) {
	item [slot] cEquip = current_equipment();

	string [] outputStrings = {
		$slot[hat] + ": " + cEquip[$slot[hat]] + "\t" + $slot[back] + ": " + cEquip[$slot[back]] + "\t" + $slot[shirt] + ": " + cEquip[$slot[shirt]],
		$slot[weapon] + ": " + cEquip[$slot[weapon]] + "\t" + $slot[off-hand] + ": " + cEquip[$slot[off-hand]] + "\t" + $slot[pants] + ": " + cEquip[$slot[pants]],
		$slot[acc1] + ": " + cEquip[$slot[acc1]] + "\t" + $slot[acc2] + ": " + cEquip[$slot[acc2]] + "\t" + $slot[acc3] + ": " + cEquip[$slot[acc3]],
		"fam: " + my_familiar() + "\t" + $slot[familiar] + ": " + cEquip[$slot[familiar]]
	};

	string rval;
	if (shortForm)
		rval = joinString(outputStrings, "\t");
	else
		rval = joinString(outputStrings, "\n");

	return rval;
}

string logEquipmentString() {
	return logEquipmentString(true);
}

void logEquipment(boolean shortForm) {
	print(logEquipmentString(shortForm));
}

void logEquipment() {
	logEquipment(false);
}



void unequip(item unequipItem) {
    if (have_equipped(unequipItem)) {
        foreach aSlot in $slots[] {
            if (equipped_item(aSlot) == unequipItem) {
                equip(aSlot, $item[none]);
                break;
            }
        }
    }
}


void unequipAll(boolean unequipFamiliar) {
// 	visit_url("/inv_equip.php?pwd&action=unequipall", true, false); // doesn't seem to be an actual shortcut
	foreach slt in $slots[] {
		if ((slt != $slot[familiar] || unequipFamiliar) && equipped_item(slt) != $item[none])
			equip(slt, $item[none]);
	}
}

void unequipAll() {
	unequipAll(true);
}



// executes the given Custom Combat Script
string executeScript(string script) {
	if (script != "") {
		script=smmRPGuardMacro(script,smmRPOwner(),smmRPLiveResources(),smmRPReservations());
		if (script.starts_with("abort Resource planner:")) abort(script);
		script=smmMuseumGuardMacro(script);
		if (script.starts_with("abort Museum:")) abort(script);
		print("executing script: " + script, "blue");
		return visit_url("fight.php?action=macro&macrotext=" + url_encode(script), true, true);
	}
	else {
		return "";
	}
}



// returns the frequency of non-combats for given location #NC #non combats
// a location with no noncombat entry in appearance_rates has no noncombats
float nonCombatChance(location aLoc) {
	if (aLoc == $location[none])
		abort("nonCombatChance: called with location none");
	foreach mob, freq in appearance_rates(aLoc)
		if (mob == $monster[none])
			return freq;
	return 0.0;
}



// wraps item_drops_array to return something that can be stored in a variable
ItemDropRecord [] normalized_item_drops_array(monster mob) {
	ItemDropRecord [int] itemDropRecordArray;
	ItemDropRecord tempIDR;
	int counter = 0;

	foreach idx, monsterDropsArray in item_drops_array(mob) {
		tempIDR = new ItemDropRecord();
		tempIDR.drop = monsterDropsArray.drop;
		tempIDR.rate = monsterDropsArray.rate;
		tempIDR.type = monsterDropsArray.type;
		itemDropRecordArray[counter] = tempIDR;
		counter++;
	}

	return itemDropRecordArray;
}


// returns pickpocket-able items dropped by aMonster, with pp-only items in array slot 0
// includes accordion-stealable items -- should it?????????????????
ItemDropRecord [int] ppItemDropsArray(monster aMonster) {
	ItemDropRecord [int] itemDropRecordArray;
	ItemDropRecord tempIDR;
	int counter = 1; // keep the first pp-only item at 0 for legacy callers
	boolean ppOnlyItemFound = false;

	foreach idx, monsterDropsArray in item_drops_array(aMonster) {
		if (monsterDropsArray.type == "p") {
			int pocketIndex=ppOnlyItemFound ? counter++ : 0;
			ppOnlyItemFound = true;
			itemDropRecordArray[pocketIndex] = new ItemDropRecord(monsterDropsArray.drop, monsterDropsArray.rate, monsterDropsArray.type);

		} else if ((monsterDropsArray.rate > 0 || monsterDropsArray.type == "0") && (monsterDropsArray.type != "n" && monsterDropsArray.type != "b"))
			itemDropRecordArray[counter++] = new ItemDropRecord(monsterDropsArray.drop, monsterDropsArray.rate, monsterDropsArray.type);
	}

	return itemDropRecordArray;
}


boolean hasPPOnly(monster amon) {
	foreach i, drop in item_drops_array(amon)
		if (drop.type=="p") return true;
	return false;
}

boolean isPPOnlyUseful(float [monster] appearances) {
	foreach foe, rate in appearances
		if (foe!=$monster[none] && rate>0 && hasPPOnly(foe)) return true;
	return false;
}

boolean isPPOnlyUseful(location zone) {
	return zone!=$location[none] && isPPOnlyUseful(appearance_rates(zone));
}

boolean hasStealableAccordion(monster amon) {
	foreach idx, monsterDropsRecord in item_drops_array(amon)
		if (monsterDropsRecord.type == "a" && monsterDropsRecord.rate > 0)
			return true;
	return false;
}


// returns true iff at least one monster at the location has an appearance rate > 0% AND
// has one pickpocket-able item
boolean isPPUseful(location aLocation) {
	float [monster] monsterMap = appearance_rates(aLocation);
	foreach m in monsterMap {
		//print("testing monster: " + m);
		if (m != $monster[none] && monsterMap[m] > 0 && count(ppItemDropsArray(m)) > 0)
			return true;
	}

	return false;
}

boolean isPPUseful() {
	return isPPUseful(my_location());
}



// bubbly potion, cloudy potion, dark potion, effervescent potion, fizzy potion, milky potion, murky potion, smoky potion, swirly potion
boolean potionsOfDoomIdentified() {
	return !("lastBangPotion819".get_property() == ""
		|| "lastBangPotion820".get_property() == ""
		|| "lastBangPotion821".get_property() == ""
		|| "lastBangPotion822".get_property() == ""
		|| "lastBangPotion823".get_property() == ""
		|| "lastBangPotion824".get_property() == ""
		|| "lastBangPotion825".get_property() == ""
		|| "lastBangPotion826".get_property() == ""
		|| "lastBangPotion827".get_property() == ""
	);
}

// potionName is one of the effects (sleepiness, drunkenness, healing, confusion, object detection, strength, moxie, mysticality, teleportation)
item potionOfDoom(string potionName) {
	assert(potionsOfDoomIdentified(), "we can't get a Dungeon of Doom potion before identifying them!");

	for i from 819 to 827 {
		string potStringer = get_property("lastBangPotion" + i);
		if (potStringer == potionName)
			return i.to_item();
	}

	assert(false, "potionOfDoom: should never get here, potionName: " + potionName);
	return $item[none];
}



// -------------------------------------
// OLFACT UTILITIES
// -------------------------------------

BanishTrackRecord [] parseTrackedMonsters() {
	string [int, int] parser = group_string(get_property("trackedMonsters"), "([^:]+):([^:]+):(\\d+)");
	BanishTrackRecord [int] rval;
	int rvalIndex = 0;
	foreach i in parser {
		rval[rvalIndex].targettedMonster = to_monster(parser[i][1]);
		rval[rvalIndex].skillUsed = to_skill(parser[i][2]);
		rval[rvalIndex].turnUsed = to_int(parser[i][3]);
		rvalIndex++;
	}
	return rval;
}



int olfactsAvailable() {
	return 3 - get_property("_olfactionsUsed").to_int();
}


// returns true if Get a Good Whiff has been called on the given monster and the effect is still active
boolean gotAGoodWhiff(monster aMonster) {
	return my_familiar() == $familiar[Nosy Nose] && get_property("nosyNoseMonster").to_monster() == aMonster;
}


// returns true if Gallapagosian Mating Call has been called on the given monster and the effect is still active
boolean callOfTheGallapagos(monster aMonster) {
	return get_property("_gallapagosMonster").to_monster() == aMonster;
}


// returns true if the Red-Nosed Snapper will track this monster
// only returns true if Red-Nosed Snapper is actually equipped
boolean isGuidedByRedNosedSnapper(monster aMonster) {
	return my_familiar() == $familiar[Red-Nosed Snapper] && get_property("redSnapperPhylum").to_phylum() == aMonster.phylum;
}


boolean hasBeenOfferedLatte(monster aMonster) {
	if (get_property("_latteMonster").to_monster() == aMonster // we've offered AND
		&& get_counters("Latte Monster", 0, 30) != "") // the counter hasn't expired
		return true;
	return false;
}


// returns true if the given monster is olfacted
// if aMonster is none, returns true if ANY monster is olfacted
boolean isOlfacted(monster aMonster) {
	if (have_effect($effect[On the Trail]) > 0) {
		if (aMonster == $monster[none]) // is ANYTHING olfacted
			return true;
		else if (to_monster(get_property("olfactedMonster")) == aMonster)
			return true;
	}

	return false;
}

// returns true if at least one target monster is olfacted
boolean isOlfacted(monster [] targetMonsters) {
	foreach idx, aMonster in targetMonsters {
		if (isOlfacted(aMonster))
			return true;
	}

	return false;
}



// returns the number of copies of the given monster in the monster queue of the location associated with the monster
// unless the monster is olfacted or sniffed or offered latte or... or... or... this will return 1
int monsterQueueCopies(monster aMonster) {
	int rval = 1;

	if (isOlfacted(aMonster)) rval += 3;
	if (hasBeenOfferedLatte(aMonster)) rval += 2;
	if (callOfTheGallapagos(aMonster)) rval += 1;
	if (isGuidedByRedNosedSnapper(aMonster)) rval += 2;
	if (gotAGoodWhiff(aMonster)) rval += 1;
	if (aMonster.phylum == $phylum[beast] && have_effect($effect[A Beastly Odor]) > 0) rval += 2;
	if (aMonster.phylum == $phylum[dude] && have_effect($effect[Ew, The Humanity]) > 0) rval += 2;

	return rval;
}



// logs the current monster's stats
void logMonsterCombatStats() {
	print("monster: " + last_monster() + " attack: " + monster_attack() + " defense: " + monster_defense() + " hp: " + monster_hp(), "green");
	print("phylum: " + monster_phylum() + " element: " + monster_element() + " elemental res: " + elemental_resistance() + " physical res: " + last_monster().physical_resistance, "green");
}



// is the item in the inventory, or stored, or equipped
boolean have_item(item anItem) {
	//print(anItem + ": " + available_amount(anItem) + ", returning: " + (available_amount(anItem) > 0));
	return available_amount(anItem) > 0;
}



// returns the item for which we have the highest number in inventory
item mostOfItem(item [] itemList) {
	sort itemList by -item_amount(value);
	return itemList[0];
}

item mostOfItemAvailable(item [] itemList) {
	sort itemList by -available_amount(value);
	return itemList[0];
}



int [item] gHatchlings;
int [item] hatchlings() {
	if (count(gHatchlings) > 0)
		return gHatchlings;

	int i = 0;
	foreach fam in $familiars[] {
		if (fam.hatchling!=$item[none]) gHatchlings[fam.hatchling] = 1;
	}
	return gHatchlings;
}


boolean is_gift(item anItem) {
	return anItem.gift;
}


boolean is_tattookit(item anItem) {
	// Permanent tattoo consumables are ordinary usable items. Temporary
	// tattoos are potions or avatar changes; no description request is needed.
	return anItem!=$item[none] && anItem.usable && !anItem.potion && !anItem.reusable
		&& !anItem.combat && anItem.to_slot()==$slot[none] && anItem.name.to_lower_case().contains_text("tattoo");
}


boolean is_skillbook(item anItem) {
	return anItem!=$item[none] && anItem.skill!=$skill[none];
}


boolean is_equipment(item anItem) {
	return anItem.to_slot() != $slot[none];
}


boolean is_hatchling(item anItem) {
	return anItem!=$item[none] && (hatchlings() contains anItem);
}


// this belongs below with the other CLL stuff, but it is used for isCopyable()
// returns the list of all reminiscences stored in the combat lover's locket
// caches the result on the first access, use cllReminiscenceClearCache() to clear it
boolean [monster] cllReminiscences() {
	boolean [monster] monsterList;

	if (!property_exists("_smm.CLLMonsters")) {
		// NOT CACHED
		string pageString = visit_url("/inventory.php?reminisce=1", false, false);
		matcher monsterMatcher = create_matcher("<option value=\"([0-9]+)\" >(.*?)</option>", pageString);
		while (find(monsterMatcher)) {
			monster aMonster = group(monsterMatcher, 2).to_monster();
			int monID = group(monsterMatcher, 1).to_int();
			monsterList[aMonster] = true;
		}

		// STORE IN CACHE
		saveAndSetProperty("logPreferenceChange", "false"); // avoid log spam
		try {
			foreach aMonster, ignore in monsterList {
				string startChar = char_at(aMonster, 0);
				string storedProperty = get_property("_smm.CLLMonstersStartingWith" + startChar);
				string storedString = aMonster.to_int() + "\t";
				if (!storedProperty.contains_text("," + storedString) && !storedProperty.starts_with(storedString)) {
					storedProperty += storedString;
					set_property("_smm.CLLMonstersStartingWith" + startChar, storedProperty);
				}
			}
			set_property("_smm.CLLMonsters", true);
		} finally {
			restoreSavedProperty("logPreferenceChange");
		}

	} else {
		// CACHE
		foreach aPropertyName, ignore in get_all_properties("_smm.CLLMonstersStartingWith", false) {
			string [int] monsterIds = get_property(aPropertyName).split_string("\t");
			foreach idx, anID in monsterIds {
				monsterList[to_monster(anID)] = true;
			}
		}
	}

	return monsterList;
}

// returns true iff the combat lover's locket can reminisce about aMonster
boolean cllHasReminiscence(monster aMonster) {
	return cllReminiscences() contains aMonster;
}

boolean isCopyable(monster aMonster) {
	return !aMonster.boss && cllHasReminiscence(aMonster);
}



// -------------------------------------
// MOOD UTILITIES
// -------------------------------------


string moodStringAppend(string moodString, string stringToAppend) {
	return moodString.joinString(stringToAppend, ", ");
}


// songs to sing, in order, if we don't have other songs filling our head
skill [] defaultSongs(string context) {
	skill [] rval = {
		$skill[Fat Leon's Phat Loot Lyric],
		$skill[The Polka of Plenty],
		$skill[Aloysius' Antiphon of Aptitude],
		$skill[Stevedave's Shanty of Superiority],
	};
	context=context.to_lower_case();
	if (context.contains_text("meat")) {
		rval[0]=$skill[The Polka of Plenty];
		rval[1]=$skill[Fat Leon's Phat Loot Lyric];
	} else {
		matcher stats=create_matcher("(?:^|[,| ])(?:stats?|mainstat|xp|mus|mys|mox)(?:$|[,| ])",context);
		if (stats.find()) {
			rval[0]=$skill[Aloysius' Antiphon of Aptitude];
			rval[1]=$skill[Stevedave's Shanty of Superiority];
			rval[2]=$skill[Fat Leon's Phat Loot Lyric];
			rval[3]=$skill[The Polka of Plenty];
		}
	}
	return rval;
}

skill [] defaultSongs() { return defaultSongs(get_property("currentMood")); }


// default facial expression
skill defaultFacialExpression() {
	if (my_primestat() == $stat[muscle])
		return $skill[Patient Smile];
	else if (my_primestat() == $stat[mysticality]) {
		if (have_skill($skill[Inscrutable Gaze]))
			return $skill[Inscrutable Gaze];
		else
			return $skill[Wry Smile];
	} else
		return $skill[Knowing Smile];
}


// default use for soul sauce
skill defaultSoulsauce() {
	return $skill[Soul Rotation];
}


// prints all the skills in the current mood
void listMood() {
	foreach idx, moodString in mood_list() {
		print(moodString);
	}
}


skill [int] moodSkills() {
	skill [int] rval;
	int idx = 0;

	foreach idx, moodString in mood_list() {
		string skillString = moodString.split_string(" \\| ")[1];
		rval[idx++] = to_skill(skillString);
	}

	return rval;
}


// the AT song buffs we currently have active
int [skill] activeSongs() {
	int [skill] activeSongs;
	foreach anEffect, duration in my_effects() {
		skill aSkill = anEffect.to_skill();
		if (aSkill.class == $class[accordion thief] && aSkill.buff
			|| anEffect == $effect[Rolando's Rondo of Resisto]) { // for some reason this isn't an AT buff
			activeSongs[aSkill] = duration;
			print(aSkill + " for " + duration + " turns");
		}
	}
	return activeSongs;
}


// the AT song buffs in the current mood
int [skill] moodSongs() {
	int [skill] moodSongs;
	foreach idx, aSkill in moodSkills() {
		if (aSkill.class == $class[accordion thief] && aSkill.buff)
			moodSongs[aSkill] = have_effect(aSkill.to_effect());
	}
	return moodSongs;
}


int countMoodSongs() {
	return count(moodSongs());
}


// the facial expression we currently have active
skill activeFacialExpression() {
	foreach anEffect in my_effects() {
		if (anEffect.to_skill().expression)
			return anEffect.to_skill();
	}
	return $skill[none];
}


// the facial expression in the current mood
skill moodFacialExpression() {
	foreach idx, aSkill in moodSkills() {
		if (aSkill.expression)
			return aSkill;
	}
	return $skill[none];
}


boolean inMood(skill aSkill) {
	return arrayContains(moodSkills(), aSkill);
}

boolean inMood(effect anEffect) {
	return arrayContains(moodSkills(), anEffect.to_skill());
}


string getMoodRaw() {
	return get_property("currentMood");
}

string getMood() {
	return getMoodRaw().replace_string(", defaultfacialexpression", "").replace_string(", default1song", "").replace_string(", default2song", "").replace_string(", default3song", "").replace_string(", default4song", "");
}


record SmmMoodCast {
	boolean valid;
	skill cast;
	effect expected;
	int quantity;
};

SmmMoodCast smmMoodCast(string row) {
	SmmMoodCast result;
	matcher action=create_matcher("(?i)^\\s*lose_effect\\s*\\|\\s*([^|]+?)\\s*\\|\\s*(?:cast|skill)\\s+(?:(\\d{1,4})\\s+)?([^|;^]+?)(?:\\s+\\^\\s+([^|;^]+?))?\\s*$",row);
	if (!action.find()) return result;
	result.quantity=action.group(2)=="" ? 1 : action.group(2).to_int();
	if (result.quantity<1 || result.quantity>1000) return result;
	result.cast=action.group(3).to_skill(); result.expected=action.group(1).to_effect();
	// Native mood_list() appends a target effect to normalized cast commands.
	if (action.group(4)!="" && action.group(4).to_effect()!=result.expected) return result;
	result.valid=result.cast!=$skill[none] && !result.cast.combat && result.expected!=$effect[none] && result.cast.to_effect()==result.expected;
	return result;
}

// How many of the wanted casts a planner hold leaves, never below zero.
int smmCastCount(int wanted, int allowed) { return max(0, min(wanted, allowed)); }

// Cast a skill out of combat, honouring the planner holds other owners keep on
// what the skill spends (current MP, banish slots, daily pools such as Cincho
// or sweat). With no reservations this is plain use_skill(). Casts fewer, or
// none, rather than break a hold, and says so. Not for recovery casts or
// combat skills.
boolean smmCast(int casts, skill sk) {
	if (casts <= 0) return true;
	int n = smmCastCount(casts, smmRPAllowedSkillUses(sk, casts));
	if (n < casts) print("smmCast: a planner hold allows " + n + " of " + casts + " casts of " + sk, "orange");
	if (n <= 0) return false;
	return smmRPUseSkill(n, sk);
}
boolean smmCast(skill sk, int casts) { return smmCast(casts, sk); }
boolean smmCast(skill sk) { return smmCast(1, sk); }

boolean smmMoodCanCast(int mp,int reserve,int quantity,int cost) {
	return reserve>=0 && mp>=reserve && quantity>0 && cost>=0 && quantity*to_float(cost)<=mp-reserve;
}

void smmMoodExecute(int reserve,boolean bounded) {
    SmmRPReservation [int] holds=smmRPReservations();
    reserve=max(reserve,smmRPReservedForOthers("mp.current",smmRPOwner(),holds));
    if (count(holds)>0) bounded=true;
	if (!bounded) {
		if (!cli_execute("mood execute")) print("moodExecute: the native mood did not finish; continuing after its reported failure.","orange");
	} else {
		int unsupported;
		foreach i, row in mood_list() {
			SmmMoodCast action=smmMoodCast(row);
			if (!action.valid) { unsupported+=1; continue; }
			if (have_effect(action.expected)>0 || !have_skill(action.cast)) continue;
			if (!smmMoodCanCast(my_mp(),reserve,action.quantity,mp_cost(action.cast))) {
				print("moodExecute: preserving "+reserve+" MP; cannot afford "+action.cast,"orange");
				continue;
			}
			if (!smmRPUseSkill(action.quantity,action.cast)) print("moodExecute: could not cast "+action.cast,"orange");
		}
		if (unsupported>0) print("moodExecute: left "+unsupported+" nonstandard mood actions to ordinary mood processing; they have no bounded MP model.","gray");
	}

	// auto-fill songs and facial expression with something
	if (!inRonin() && count(my_effects()) > 0) { // don't auto-fill in ronin
		// EXPRESSION
		// A cast that fails here (usually for want of MP) is reported and the day
		// goes on: the next moodExecute tries again.
		skill expression=defaultFacialExpression();
		if (activeFacialExpression() == $skill[none] && expression!=$skill[none] && have_skill(expression)) {
			if (!smmMoodCanCast(my_mp(),reserve,1,mp_cost(expression)))
				print("moodExecute: not enough unreserved MP to fill facial expression with " + expression, "red");
			else if (!smmRPUseSkill(1, expression))
				print("moodExecute: could not fill facial expression with " + expression, "red");
		}

		// SONGS
		int songSpace = maxAccordionSongs() - count(activeSongs());
		foreach idx, buffSkill in defaultSongs() {
			if (songSpace <= 0) break;
			if (!have_skill(buffSkill)) continue;
			if (have_effect(buffSkill.to_effect()) == 0) {
				if (!smmMoodCanCast(my_mp(),reserve,1,mp_cost(buffSkill))) {
					print("moodExecute: not enough mp to fill song space with " + buffSkill, "red");
					continue;
				}
				if (smmRPUseSkill(1, buffSkill))
					songSpace--;
				else
					print("moodExecute: could not fill song space with " + buffSkill, "red");
			}
		}

		// SOUL SAUCE
		if (my_soulsauce() >= 95) {
			if (!smmRPUseSkill(1, defaultSoulsauce())) print("moodExecute: could not spend soul sauce on " + defaultSoulsauce(), "red");
		}
	}
}

void moodExecute() { smmMoodExecute(0,false); }
void moodExecute(int reserve) { smmMoodExecute(max(0,reserve),true); }


void setMoodRaw(string moodString) {
// 	print("setMoodRaw: " + moodString, "blue");
	string parsedMoodString = moodString.replace_string("|", ","); // the CLI parser doesn't like commas
	cli_execute("mood " + parsedMoodString);
}


// will replace "[primestat]" in the moodString with the abbreviation of the prime stat
// will attempt to fill out missing songs or facial expressions with something minimally useful (mp regen? or xp?)
void setMood(string moodString) {
	print("setMood: " + moodString, "blue");

	string parsedMoodString = moodString.replace_string("[primestat]", statAbbr(my_primestat()));

	// instead of doing this here, let's try in moodExecute()
// 	setMoodRaw(parsedMoodString); // so we can properly detect the expression
// 	if (activeFacialExpression() == $skill[none] && !moodString == "apathetic")
// 		parsedMoodString = parsedMoodString.moodStringAppend("defaultfacialexpression");
//
// 	setMoodRaw(parsedMoodString); // so we can properly count the songs in the mood
// 	int songSpace = maxAccordionSongs() - count(activeSongs());
// 	print("song space: " + songSpace);
// 	if (songSpace > 0 && !moodString.contains_text("apathetic"))
// 		parsedMoodString = parsedMoodString.moodStringAppend("default" + songSpace + "song");

	setMoodRaw(parsedMoodString);
	boolean unused = cli_execute("mood execute");
}


void setCurrentMoodRaw(string tweakMood) {
	setMoodRaw(moodStringAppend(kDefaultMood, tweakMood));
}


// set the mood to the default (currently "current"), adjusted by tweakMood, which will be appended with a comma
void setCurrentMood(string tweakMood) {
	setMood(moodStringAppend(kDefaultMood, tweakMood));
}


// set the default mood with no extraneous moods
void setDefaultMoodRaw() {
	setMoodRaw(kDefaultMood);
}


// set the mood to the default, adding expressions or songs as necessary to max out expressions (1) and songs (usually 4)
void setDefaultMood() {
	setMood(kDefaultMood);
}


// always raw
void setNoMood() {
	setMoodRaw(kNoMood);
	assert(count(moodSkills()) == 0, "setNoMood: set mood to apathetic, but the apathetic mood has triggers");
}


void saveMood() {
	saveProperty("currentMood");
}

void saveAndSetMood(string newMood) {
	saveMood();
	setCurrentMood(newMood);
}

void restoreSavedMood() {
	restoreSavedProperty("currentMood");
}

boolean haveSavedMood() {
	return haveSavedProperty("currentMood");
}

void deleteSavedMood() {
	deleteSavedProperty("currentMood");
}



// make sure the default mood ("current") is set up correctly
void setUpMood() {
	string moodString;
	if (!inRonin()) {
		string className = replace_string(my_class().to_lower_case(), " ", "");
		moodString = "current extends unrestricted, " + className;
	} else {
		moodString = "current extends apathetic";
	}
	print("setUpMood: " + moodString, "blue");
	setMoodRaw(moodString);
	setMoodRaw("current");
	mood_execute(1);
}



// cast in-mood bloody skills until they are at buffTurns turns
// should be called with a decent amount of mp
boolean burnHP(int buffTurns) {
// 	if (my_maxhp() < kCocoonHealing) {
// 		int tries = 0;
// 		float mp_mod = .1;
// 		repeat {
// 			tries++;
// 			string temp_max_string = "hp, " + mp_mod + " mp";
// 			print("max " + temp_max_string);
// 			maximize(temp_max_string, 1, 2, true, true);
// 			print("max mp " + numeric_modifier("Generated:_spec", "Maximum MP"));
// 			if (numeric_modifier("Generated:_spec", "Maximum MP") < my_mp()) mp_mod *= 10;
// 		} until (tries > 3 || numeric_modifier("Generated:_spec", "Maximum MP") >= my_mp());
//
// 		if (numeric_modifier("Generated:_spec", "Maximum MP") < my_mp())
// 			abort("unable to get more hp without losing mp");
// 	}

	// calculate mp cost for all the healing we're going to do
	int casts = 0;
	foreach idx, aSkill in BloodySkillsArray {
		effect buff = aSkill.to_effect();
		if (have_effect(buff) < buffTurns && have_skill(aSkill) && inMood(buff)) {
			int turnsToGet = buffTurns - have_effect(buff);
			int turnsPerCast = turns_per_cast(aSkill);
			casts += ceil(turnsToGet / to_float(turnsPerCast));
		}
	}
	if (casts == 0) return true;

	if (my_maxhp() < kCocoonHealing) {
		if (!smmUtilsConfirm("burnHP: proceed with max hp " + my_maxhp() + " less than " + kCocoonHealing + "?\nTry maximize 5 mp, hp 1000 min", true))
			abort();
// 		maximize("5 mp, hp 1000 min", false); // this ensures we don't lose mp while increasing the max hp as well
	}

	int hpNeeded = casts * 30;
	int maxHP = my_maxhp();
	int cocoonsNeeded = ceil(hpNeeded / to_float(min(maxHP, kCocoonHealing))) + 1;
	if (my_mp() < cocoonsNeeded * 20)
		abort ("burnHP: not enough mana, need: " + (cocoonsNeeded * 20));
	else
		print("have enough mana", "green");

	// buff it up
	boolean success = true;
	foreach idx, aSkill in BloodySkillsArray {
		effect buff = aSkill.to_effect();
		if (have_effect(buff) < buffTurns && have_skill(aSkill) && inMood(buff)) {
			int turnsToGet = buffTurns - have_effect(buff);
			int turnsPerCast = turns_per_cast(aSkill);
			int castAccumulator = ceil(turnsToGet / to_float(turnsPerCast));

			while (castAccumulator > 0) {
				int numberOfCasts = min(castAccumulator, floor(my_hp() / 30.0));
				print("casting " + aSkill + " " + numberOfCasts + " times", "blue");

				success = smmRPUseSkill(numberOfCasts, aSkill) && success;
				castAccumulator -= numberOfCasts;

				// recover HP only if we have more casting to do
				if (castAccumulator > 0)
					success = success && smmRPUseSkill(1, $skill[Cannelloni Cocoon]); // won't cast unless the bloody skill cast was successful

				if (!success)
					return false;
			}
		}
	}

	return true;
}

void burnHP() {
	burnHP(1000);
}



void hpMood() {
	int lowestBloodyEffectDuration = 1000;
	skill lowestBloodySkill;
	if (my_hp() == my_maxhp() && my_maxhp() > 300) {
		foreach idx, aSkill in BloodySkillsArray {
			effect buff = aSkill.to_effect();
			if (have_effect(buff) < lowestBloodyEffectDuration && have_skill(aSkill)) {
				lowestBloodyEffectDuration = have_effect(buff);
				lowestBloodySkill = aSkill;
			}
		}

		if (lowestBloodyEffectDuration < 1000)
			smmRPUseSkill(lowestBloodySkill);
	}
}



// Similar to the CLI command "burn" with these exceptions:
// 1) activates missing mood effects first. With an MP limit, only explicit
// noncombat buff casts that fit above the reserve run; arbitrary mood commands
// wait for ordinary mood processing. At or below a reserve, nothing runs.
// 2) then resets the mood to the default mood -- this causes spare mp to be spent on the main buffs first
// and then, once those are max'ed out, the rest of the mp amount will be spent on the rest of the actual current mood.
// 3) once all buffs in the mood have been max'ed (more than ~1000 turns), will pick the buff in the default mood with
// the lowest number of turns and blow the rest of the burnAmount on that.
// 4) a negative burnAmount acts like burn in that it saves abs(burnAmount) mp with the above restrictions. A zero burnAmount represents "burn *" i.e. burn all mp
//
// This is most appropriate in aftercore.
// The MP burnMP leaves: a negative amount is a reserve to keep, zero burns
// everything, a positive amount is spent from what is held now.
int burnMPTarget(int burnAmount, int mp) {
	if (burnAmount < 0) return -burnAmount;
	if (burnAmount == 0) return 0;
	return max(0, mp - burnAmount);
}

// True when a reserve was asked for and MP is already at or under it, so
// nothing may be spent: not on the mood either.
boolean burnMPHoldsReserve(int burnAmount, int mp) {
	return burnAmount < 0 && mp <= burnMPTarget(burnAmount, mp);
}

// MP another owner holds in the shared resource planner (resources reserve
// mp.current quest 200) is never burned: a reserve becomes at least the hold,
// and a positive amount is cut to what lies above it.
int burnMPHonorHold(int burnAmount, int mp, int held) {
	if (held <= 0) return burnAmount;
	if (burnAmount <= 0) return -max(held, -burnAmount);
	if (mp - held <= 0) return -held;
	return min(burnAmount, mp - held);
}

int burnMPHeldForOthers() {
	if (get_property("smmPlanner.reservations") == "") return 0;
	string owner = get_property("smmPlanner.owner");
	if (owner == "") owner = "legacy";
	return smmRPReservedForOthers("mp.current", owner, smmRPReservations());
}

void burnMP(int burnAmount) {
	int held = burnMPHeldForOthers();
	if (held > 0) {
		int honored = burnMPHonorHold(burnAmount, my_mp(), held);
		if (honored != burnAmount) print("burnMP: keeping " + held + " mp held for other work (resources status)", "blue");
		burnAmount = honored;
	}
	print("burnMP burning " + burnAmount + " mp with current mood: " + getMood() + " (raw: " + getMoodRaw() + ")", "blue");

	string currentMood = getMoodRaw();
	if (currentMood == "" || currentMood == kNoMood)
		return;

	int heldMP=smmRPReservedForOthers("mp.current",smmRPOwner(),smmRPReservations());
	if (heldMP>0) burnAmount=-max(heldMP,burnMPTarget(burnAmount,my_mp()));
	int targetMP = burnMPTarget(burnAmount, my_mp());

	// The reserve comes first. Under it, the mood is not run here: KoLmafia runs
	// it before each adventure anyway, and spending the reserve on buffs is what
	// left fights without MP.
	if (burnMPHoldsReserve(burnAmount, my_mp())) {
		print("burnMP: " + my_mp() + " mp is at or under the " + targetMP + " to keep; nothing spent", "blue");
		return;
	}

	// then spend mp to ensure all in-mood effects are active
	int mpBefore = my_mp();
	if (burnAmount==0) moodExecute(); else moodExecute(targetMP);

	// The mood may have taken us to the reserve: there is no MP left to burn.
	if (burnMPHoldsReserve(burnAmount, my_mp())) {
		print("burnMP done, mp: " + my_mp(), "blue");
		return;
	}

	// if we already spent all the mp we wanted to, exit now
	if (burnAmount > 0) {
		burnAmount -= (mpBefore - my_mp());
		if (burnAmount <= 0)
			return;
	}
	// Native bulk burning invokes its own casts and CLI hooks. While any
	// reservation exists, only the checked mood casts above are authorized.
	if (count(smmRPReservations())>0) {
		print("burnMP: deferred native bulk burning while shared resources are reserved","blue");
		return;
	}

	// then, switch to the default mood and "burn" all mp on that -- this should get us to about 1000 adv of each effect in the default mood
	skill [int] defaultMoodSkills;
	try {
		saveAndSetProperty("logPreferenceChange", "false"); // try to avoid log spam with this
		// if we have Gygaxian Libram set to be cast, it will drain all our mp without leaving anything for anything else
		saveAndSetProperty("libramSkillsHardcore", "none");
		saveAndSetProperty("libramSkillsSoftcore", "none");
		if (burnAmount!=0) saveAndSetProperty("lastChanceBurn", "");

		setDefaultMoodRaw(); // we don't want any extraneous stuff that setDefaultMood might do
		defaultMoodSkills = moodSkills();

		if (burnAmount == 0)
			cli_execute("burn *");
		else
			cli_execute("burn " + burnAmount);
	} finally {
		setMoodRaw(currentMood); // native mood switching does not execute triggers

		restoreSavedProperty("libramSkillsSoftcore");
		restoreSavedProperty("libramSkillsHardcore");
		if (burnAmount!=0) restoreSavedProperty("lastChanceBurn");
		restoreSavedProperty("logPreferenceChange");
	}

	// burn as much of the rest as we can on Gygaxian Libram
	while (have_skill($skill[Summon Dice]) && (my_mp() - mp_cost($skill[Summon Dice])) > targetMP && smmRPUseSkill(1, $skill[Summon Dice]));

	// if we still have mp to burn here, dump it all on one buff to avoid wasting it -- this also makes future burning quicker since it will have 1 less buff to top up
// 	if (targetMP == 0 || my_mp() > smm_abs(targetMP)) {
// 		sort defaultMoodSkills by have_effect(value.to_effect());
// 		foreach i, aSkill in defaultMoodSkills
// 			if (have_effect(aSkill.to_effect()) > 1000 && mp_cost(aSkill) > 0 && have_skill(aSkill)) {
// 				smmRPUseSkill(floor((my_mp() - targetMP) / to_float(mp_cost(aSkill))), aSkill);
// 				break;
// 			}
// 	}

    print("burnMP done, mp: " + my_mp(), "blue");
}

void burnMP() {
	int amountToSave = gUnrestrictedManaToSave;
	if (my_basestat($stat[mysticality]) > amountToSave)
		amountToSave = my_basestat($stat[mysticality]);
	burnMP(-amountToSave);
}


void burnExtraMP() {
	float manaBurningThreshold = "manaBurningThreshold".get_property().to_float();
	if (manaBurningThreshold < 0) // a negative value means don't burn mana
	{
		// don't burn anything, but keep expiring buffs up, as burnMP did: not without a mood
		if (getMoodRaw() != "" && getMoodRaw() != kNoMood) moodExecute();
	}
	else
		burnMP(min(-100, -get_property("manaBurningThreshold").to_float() * my_maxmp())); // save at least 100 mana, or use the threshold, whichever is saving more mana
}



boolean isBeatenUp() {
	return have_effect($effect[Beaten Up]) > 0;
}


void ensure_not_beaten_up() {
	if (!isBeatenUp()) return;
	// Reserve hot-tub soaks for effects such as Coated in Slime. Do not let
	// casting an unavailable cure trigger implicit MP recovery or purchases.
	skill cure=$skill[Tongue of the Walrus];
	if (have_skill(cure) && my_mp()>=mp_cost(cure)) smmRPUseSkill(1,cure);
	if (isBeatenUp()) print("Beaten Up remains: Tongue of the Walrus could not cure it with MP on hand; hot-tub soaks are reserved.","orange");
}

boolean ensureNotBeatenUp() {
	ensure_not_beaten_up();
	return !isBeatenUp();
}


boolean isPoisoned() {
	return have_effect($effect[Hardly Poisoned at All]) > 0 || have_effect($effect[A Little Bit Poisoned]) > 0 || have_effect($effect[Somewhat Poisoned]) > 0 || have_effect($effect[Really Quite Poisoned]) > 0 || have_effect($effect[Majorly Poisoned]) > 0;
}

boolean ensureNotPoisoned() {
	// if any buffed stat is at or below 100 while we're out of ronin, we're most likely trying to get to FantasyRealm or some other place that requires stats below 100
	// in which case, DO NOT remove the debuff
	if (!inRonin()
		&& (my_buffedstat($stat[muscle]) <= 100
			|| my_buffedstat($stat[mysticality]) <= 100
			|| my_buffedstat($stat[moxie]) <= 100)) {
		// do nothing

	} else if (isPoisoned()) {
		fullAcquire($item[anti-anti-antidote]);
		museumSafeUse(1, $item[anti-anti-antidote]);
	}
	return !isPoisoned();
}

boolean ensureNoTeleportitis() {
	if (have_effect($effect[Teleportitis]) > 0) {
		fullAcquire($item[soft green echo eyedrop antidote]);
		if (item_amount($item[soft green echo eyedrop antidote])>0 && smmMuseumMaySpend($item[soft green echo eyedrop antidote],1))
			cli_execute("uneffect Teleportitis");
	}
	return have_effect($effect[Teleportitis]) == 0;
}

// includes poison, teleportitis, and Beaten Up
// returns true if all debuffs were removed
boolean ensureNotDebuffed() {
	boolean rval = true;
	rval = ensureNotBeatenUp() && rval;
	rval = ensureNotPoisoned() && rval;
	rval = ensureNoTeleportitis() && rval;
	return rval;
}


// heal up to the given hp or higher
boolean smmHealToHP(int target, boolean allowRestore) {
 target=min(target,my_maxhp());
 while (my_hp()<target) {
  skill healer=$skill[none];
  if (target-my_hp()<=10 && have_skill($skill[Lasagna Bandages])) healer=$skill[Lasagna Bandages];
  else if (have_skill($skill[Cannelloni Cocoon])) healer=$skill[Cannelloni Cocoon];
  else if (have_skill($skill[Lasagna Bandages])) healer=$skill[Lasagna Bandages];
  if (healer==$skill[none]) return false;
  int cost=mp_cost(healer);
  int held=burnMPHeldForOthers();
  if (cost<0 || held+cost>my_maxmp()) return false;
  if (allowRestore && my_mp()<held+cost) {
   int casts=smmHealingCastsNeeded(my_hp(),my_maxhp(),target,healer==$skill[Cannelloni Cocoon] ? 1000 : 10);
   if (!smmRestoreMP(min(my_maxmp(),held+casts*cost))) return false;
  }
  // Native use_skill can recover MP itself: refuse before calling it.
  if (my_mp()<held+cost || smmRPAllowedSkillUses(healer,1)<1) return false;
  int before=my_hp();
  if (!smmRPUseSkill(1,healer) || my_hp()<=before) return false;
 }
 return true;
}

void haveAtLeastHP(int minHP) {
 if (!smmHealToHP(minHP,false)) abort("Healing needs an available skill and unreserved MP, with observed HP progress.");
}

void haveAtLeastHPWithMPRestore(int minHP) {
 if (!smmHealToHP(minHP,true)) abort("Healing could not reach its target with the permitted MP sources.");
}

void healIfRequired(float hpFractionMin) {
	haveAtLeastHP(my_maxhp() * hpFractionMin);
}

float gkDefaultHealPercent = 0.9; // heal at least to 90%

// heal if 10% less than max hp
void healIfRequired() {
	healIfRequired(gkDefaultHealPercent);
}

// restores enough mp to heal to max hp
void healIfRequiredWithMPRestore(float hpFractionMin) {
 haveAtLeastHPWithMPRestore(my_maxhp()*hpFractionMin);
}

void healIfRequiredWithMPRestore() {
	healIfRequiredWithMPRestore(gkDefaultHealPercent);
}


void healToMax() {
	healIfRequired(1.0);
}

void healToMaxWithMPRestore() {
	healIfRequiredWithMPRestore(1);
}


void coco() {
	healIfRequiredWithMPRestore();
}

void cocoa() {
	healToMaxWithMPRestore();
}


// includes removing Beated Up
void healAndRemoveDebuffs(float hpFractionMin) {
	ensureNotDebuffed(); //  includes poisoned
	healIfRequired(hpFractionMin);
}

void healAndRemoveDebuffs() {
	healAndRemoveDebuffs(gkDefaultHealPercent);
}

void healAndRemoveDebuffsWithMPRestore(float hpFractionMin) {
 if (have_effect($effect[Beaten Up])>0 && have_skill($skill[Tongue of the Walrus])) {
  int needed=burnMPHeldForOthers()+mp_cost($skill[Tongue of the Walrus]);
  if (needed<=my_maxmp() && my_mp()<needed) smmRestoreMP(needed);
 }
 ensureNotDebuffed();
 haveAtLeastHPWithMPRestore(my_maxhp()*hpFractionMin);
}

void healAndRemoveDebuffsWithMPRestore() {
	healAndRemoveDebuffsWithMPRestore(gkDefaultHealPercent);
}



// returns true if a counter is set to expire between now and max_turns
boolean check_counters(int max_turns, boolean should_abort) {
	string kCounterWarningDoneKey = "_smm.CounterWarningDone";

	boolean has_warned = to_boolean(get_property(kCounterWarningDoneKey));
	boolean will_expire = get_counters("", 0, max_turns) != "";

	if (will_expire && has_warned) {
		set_property(kCounterWarningDoneKey, "false");
		return false;
	}

	if (will_expire && should_abort) {
		set_property(kCounterWarningDoneKey, "true");
		abort("A counter is about to expire.");
	}

	if (!will_expire)
		set_property(kCounterWarningDoneKey, "false");

	return will_expire;
}

// returns true if a counter is set to expire next turn
boolean check_counters(boolean should_abort) {
	return check_counters(0, should_abort);
}



// returns true if the given page is an error page
boolean isErrorPage(string checkPage) {
	if (checkPage == "") return true;
	if (checkPage.contains_text("A voice from the terminal says")) return true; // error at ?? Source Terminal?
	if (checkPage.contains_text("<td>You shouldn't be here.<center>")) return true; // not dressed for Obligatory Pirate's Cove
	if (checkPage.contains_text("That isn't a place you can get to the way you're dressed.")) return true; // not dressed for Palindome
	if (checkPage.contains_text("Resistance Required]")) return true; // not enough elemental res

	if (checkPage.contains_text("<td>You're not currently at sea.<center>")) return true; // adv at PirateRealm sea, but we're not at sea
	if (checkPage.contains_text("You're not currently on island time.")) return true; // adv at PirateRealm Island, but we're not at an island
	if (checkPage.contains_text("None of your stats can be higher than 100")) return true; // stats too high for PR

	return false;
}


boolean isWinPage(string checkPage) {
	return checkPage.contains_text("You win the fight!");
}



string makeClickableCommand(string commandName, string command, boolean confirm) {
	string confirm_string = "confirm+";
	if (!confirm) confirm_string = "";
	return "<strong style=\"color:blue;\"><a href=\"KoLmafia/sideCommand?cmd=" + commandName + "+" + confirm_string + command + "&pwd=" + my_hash() + "\">" + command + "</a></strong>";
}



boolean isOysterDay() {
	return holiday().contains_text("Oyster Egg Day");
}

boolean isSneakyPeteDay() {
	return holiday().contains_text("St. Sneaky Pete's Day");
}



// returns the number of the last choice option -- which is usually the "do nothing" or "get out of here" option
int last_choice_option() {
	int lastChoiceOption;
	string [int] choices = available_choice_options();
	foreach num, choice_text in choices {
		lastChoiceOption = num;
	}
	return lastChoiceOption;
}

// run_choice on the the last choice option -- which is usually the "do nothing" or "get out of here" option
buffer run_last_choice_option() {
	return run_choice(last_choice_option());
}



boolean isChoicePage(string lastPage) {
	return lastPage.contains_text("choice.php");
}

boolean isFightPage(string lastPage) {
	// Noncombats and error pages are not fights. Require a combat action or
	// continuation link rather than treating every non-choice page as combat.
	matcher fightLink=create_matcher("(?i)<(?:form|a)\\b[^>]*(?:action|href)\\s*=\\s*[\"']?/?fight\\.php(?:[?\"'\\s>]|$)",lastPage);
	return fightLink.find();
}



boolean canPickpocket() {
	return (my_class() == $class[Disco Bandit]
		|| my_class() == $class[Accordion Thief]
		|| equipped_amount($item[tiny black hole]) >= 1
		|| equipped_amount($item[mime army infiltration glove]) >= 1);
}



boolean isPizzaWorkshed() {
	return get_workshed() == $item[diabolic pizza cube];
}

boolean isAsdonWorkshed() {
	return get_workshed() == $item[Asdon Martin keyfob (on ring)];
}

// KoL's workshed visit scheduler (sachamm/KoL#611, #123 here) names the
// visitor it installed in smm.workshed.scheduledVisitor (an item id) and
// clears it around its own harvest and at the return. While that visitor is
// installed, the automatic Asdon refuels and drives and the automatic cabinet
// consult leave it alone: they would buy fuel, abort on a failed refuel or
// take the scheduler's consult, and hide a missed return.
boolean smmWorkshedVisitorHeldFrom(string scheduled, item installed, item wanted) {
	return wanted != $item[none] && installed == wanted && is_integer(scheduled) && length(scheduled) < 10
		&& scheduled.to_int() == wanted.to_int();
}
boolean smmWorkshedVisitorHeld(item wanted) {
	return smmWorkshedVisitorHeldFrom(get_property("smm.workshed.scheduledVisitor"), get_workshed(), wanted);
}
boolean asdonAutomationHeld() { return smmWorkshedVisitorHeld($item[Asdon Martin keyfob (on ring)]); }

boolean isColdMedicineWorkshed() {
	return get_workshed() == $item[cold medicine cabinet];
}

boolean isTrainshed() {
	return get_workshed() == $item[none];
}



boolean vipLoungeAvailable() {
	return count(get_clan_lounge()) > 0;
}



float pickpocketChance() {
	return numeric_modifier("Pickpocket Chance");
}



// returns all equipment that can be equipped in aSlot
boolean [item] equipmentForSlot(slot aSlot) {
	slot testSlot = aSlot;
	if (aSlot == $slot[acc2] || aSlot == $slot[acc3])
		testSlot = $slot[acc1];

	boolean [item] rval;
	foreach anItem in $items[]
		if (anItem.to_slot() == testSlot)
			rval[anItem] = true;
	return rval;
}



// returns a map relating equipment to count of the given string within the equipment name.
int [item] lettersForSlot(slot checkSlot, string countMe, boolean shouldPrint) {
	int [item] rval;
	item [int] sortData;
	int i;
	int amt;
	foreach anItem in equipmentForSlot(checkSlot) {
		amt = count_string(anItem, countMe);
		rval[anItem] = amt;
		sortData[i++] = anItem;
	}

	if (shouldPrint) {
		sort sortData by -rval[value];
		foreach idx, anItem in sortData
			print(anItem + ": " + rval[anItem] + ", have: " + available_amount(anItem));
	}

	return rval;
}

int [item] lettersForSlot(slot checkSlot, string countMe) {
	return lettersForSlot(checkSlot, countMe, true);
}


// wantMost == false means want least
void equipWithLetters(string aLetter, boolean wantMost) {
	// use our equipment slots to remember which accessories we've already identified as the best-in-slot
	equip($slot[acc1], $item[none]);
	equip($slot[acc2], $item[none]);
	equip($slot[acc3], $item[none]);

	foreach azlot in $slots[hat, back, shirt, weapon, off-hand, pants, acc1, acc2, acc3] {
		int i;
		item [int] sortData;
		int [item] slotData = lettersForSlot(azlot, aLetter, false);

		foreach it, letters in slotData
			if (((wantMost && letters > 0) || (!wantMost && letters < 3)) && available_amount(it) > 0) sortData[i++] = it;
		print("sorting " + count(sortData) + " items for slot " + azlot);

		if (wantMost)
			sort sortData by -slotData[value];
		else
			sort sortData by slotData[value];

		item bestItem;
		int bestLetters;
		int bestPower;
		foreach idx, anItem in sortData {
			int itPower = get_power(anItem);
// 			print("letters: " + slotData[anItem] + ", bestLetters: " + bestLetters + ", bestPower: " + bestPower + ", weapon hands: " + weapon_hands(anItem));
			if (((wantMost && slotData[anItem] >= bestLetters) || (!wantMost && slotData[anitem] <= bestLetters))
				&& itPower > bestPower && weapon_hands(anItem) < 2 && can_equip(anItem)
				&& (item_type(anItem) != "accessory" || equipped_amount(anItem) == 0)) {
				print("for slot: " + azlot + ": " + anItem + "(" + itPower + " power) with " + slotData[anItem] + " " + aLetter + "'s is better than " + bestItem + "(" + bestPower + " power) with " + bestLetters, "green");
				bestItem = anItem;
				bestLetters = slotData[anItem];
				bestPower = itPower;
			}
		}

		equip(azlot, bestItem);
	}
}



void removeEffectsWithLetter(string aLetter) {
	foreach ef in my_effects() {
		if (ef.to_string().to_lower_case().contains_text(aLetter.to_lower_case()) && smmUtilsConfirm("Remove " + ef + "?", true)) {
			boolean unuused = cli_execute("uneffect " + ef);
		} else
			print("no " + aLetter + " in " + ef);
	}
}



string expandOutfits(string maxString) {
	string rval = maxString;
	matcher aMatcher = create_matcher("outfit\\s+([^,]+)", maxString);
	while (find(aMatcher)) {
		string outfitName = strip(group(aMatcher, 1), "' \"");
		foreach key,doodad in outfit_pieces(outfitName) {
			rval = maxStringAppend(rval, "equip " + to_string(doodad));
		}
	}
	return rval;
}



item [slot] slotted_outfit_pieces(string outfitName) {
	item[slot] rval;
	int accessoryNumber = 1;

	foreach idx, anItem in outfit_pieces(outfitName) {
		slot itemSlot = to_slot(anItem);
		if (itemSlot == $slot[acc1]) {
			switch (accessoryNumber) {
				case 1:
					break;

				case 2:
					itemSlot = $slot[acc2];
					break;

				case 3:
					itemSlot = $slot[acc3];
					break;

				default:
					abort("slotted_outfit_pieces: invalid accessory number: " + accessoryNumber);
			}
			accessoryNumber++;
		}
		rval[itemSlot] = anItem;
	}

	return rval;
}


// return the number of weapon or off-hand items explicitly requested in the maxStringToTest
int countHandsUsed(string maxString) {
	int rval = 0;
	string maxStringToTest = expandOutfits(maxString);
	matcher aMatcher = create_matcher("(?<!-)equip\\s+([^,]+)", maxStringToTest);
	while (find(aMatcher)) {
		item anItem = to_item(strip(group(aMatcher, 1), "' \""));
		if (anItem == $item[none]) abort("couldn't convert '" + group(aMatcher, 1) + "' to an item");
		slot aSlot = to_slot(anItem);
		//print("found " + to_item(group(aMatcher, 1)) + ": " + aSlot);
		if (aSlot == $slot[weapon] || aSlot == $slot[off-hand])
			rval++;
	}
	return rval;
}


int count_accessories(string maxString) {
	int rval = 0;
	string maxStringToTest = expandOutfits(maxString);
	matcher aMatcher = create_matcher("(?<!-)equip\\s+([^,]+)", maxStringToTest);
	while (find(aMatcher)) {
		item anItem = to_item(strip(group(aMatcher, 1), "' \""));
		if (anItem == $item[none]) abort("couldn't convert '" + group(aMatcher, 1) + "' to an item");
		slot aSlot = to_slot(anItem);
		if (aSlot == $slot[acc1] || aSlot == $slot[acc2] || aSlot == $slot[acc3])
			rval++;
	}
	return rval;
}



// returns true iff the maxString contains a "-equip" directive for the given item
boolean wantsToNotEquip(string maxString, item anItem) {
	matcher desc_matcher = create_matcher("-equip ([^,]+)", maxString);
	while (find(desc_matcher)) {
		if (to_item(group(desc_matcher, 1)) == anItem)
			return true;
	}
	return false;
}

// returns true iff in the given maxString there is an equip directive for a melee weapon OR
// a "melee" directive
boolean wantsToEquipMelee(string maxString) {
	// melee?
	string [] directives = split_string(maxString, ", ");
	if (arrayContains(directives, "melee"))
		return true;

	// +equip a melee weapon?
	string maxStringToTest = expandOutfits(maxString);
	matcher desc_matcher = create_matcher("(?<!-)equip\\s+([^,]+)", maxStringToTest);
	while (find(desc_matcher)) {
		if (weapon_type(to_item(group(desc_matcher, 1))) == $stat[muscle])
			return true;
	}
	return false;
}


boolean wantsToEquip(string maxString, item anItem) {
	string maxStringToTest = expandOutfits(maxString);
	matcher desc_matcher = create_matcher("(?<!-)equip\\s+([^,]+)", maxStringToTest);
	while (find(desc_matcher)) {
		if (to_item(group(desc_matcher, 1)) == anItem)
			return true;
	}
	return false;
}

// returns true iff all of checkSlot's available room is taken up by "equip" directives in the given maxString
// for most things available room = 1
// weapons = 2, or 1 with an off-hand item, further complicated by 2H items and the left-hand man
// off-hand = 0 with 2H weapon, 1 normally, or 2 with left-hand man
// accessories = 3
boolean wantsToEquip(string maxString, slot checkSlot) {
	string maxStringToTest = maxString.expandOutfits();
	matcher equipMatcher = create_matcher("(?<!-)equip\\s+([^,]+)", maxStringToTest);

	int offHands = 1;
	int totalHands = 2;
    // maximizing with the Left-Hand Man doesn't work
	//if (my_familiar() == $familiar[Left-Hand Man]) {
	//	totalHands++;
	//	offHands++;
	//}

	int weaponsEquipped = 0;
	int offhandsEquipped = 0;
	int accessoriesEquipped = 0;
	while (find(equipMatcher)) {
		item equippedItem = to_item(group(equipMatcher, 1));
		assert(equippedItem != $item[none], "could not convert the item in the max string to an item object");
		slot equippedItemSlot = equippedItem.to_slot();

		// if we're looking at a weapon or offhand, check 2H weapons and more than 1 weapon as well
		if (equippedItemSlot == $slot[acc1] || equippedItemSlot == $slot[acc2] || equippedItemSlot == $slot[acc3])
			accessoriesEquipped++;
		else if (equippedItemSlot == $slot[off-hand])
			offhandsEquipped++;
		else if (equippedItemSlot == $slot[weapon] && weapon_type(equippedItem) != $stat[none]) // stat none weapons are weird for some reason
			weaponsEquipped += weapon_hands(equippedItem);

		if ((checkSlot == $slot[off-hand] || checkSlot == $slot[weapon]) && weaponsEquipped + offhandsEquipped >= totalHands)
			return true;
		else if (checkSlot == $slot[off-hand] && offhandsEquipped + max(0, weaponsEquipped - 1) >= offHands)
			return true;
		else if ((checkSlot == $slot[acc1] || checkSlot == $slot[acc2] || checkSlot == $slot[acc3]) && accessoriesEquipped >= 3)
			return true;
		else if (equippedItemSlot == checkSlot && !(checkSlot == $slot[acc1] || checkSlot == $slot[acc2] || checkSlot == $slot[acc3] || checkSlot == $slot[off-hand] || checkSlot == $slot[weapon]))
			return true;
	}

// 	if ((checkSlot == $slot[weapon] || checkSlot == $slot[off-hand]) && weaponsEquipped >= 1)
// 		return maxStringToTest.contains_text("+club") || maxStringToTest.contains_text("type club") || maxStringToTest.contains_text("+accordion") || maxStringToTest.contains_text("type accordion");

	return false;
}


// returns true if the given maximize string allows equipping the given item
// i.e. we're not already equipping an item in the same slot
boolean canEquipWithMaxString(string maxString, item anItem) {
	string actualMaxString = expandOutfits(maxString);
	if (anItem.to_slot()==$slot[none] || actualMaxString.wantsToNotEquip(anItem)) return false;
	if (actualMaxString.wantsToEquip(anItem)) return true;
	if (anItem.to_slot()==$slot[weapon] && weapon_hands(anItem)+countHandsUsed(actualMaxString)>2) return false;
	return !actualMaxString.wantsToEquip(to_slot(anItem));
}

// returns true if the current automated dressup string allows equipping the given item
boolean canEquipWithExistingAutomatedDressup(item anItem) {
	string maxString = get_property(kDressupMaxStringKey);
	return canEquipWithMaxString(maxString, anItem);
}



string maxStringAppendIfPossibleToEquip(string maxString, item itemToEquip) {
	if (wantsToEquip(maxString,itemToEquip)) return maxString;
	if (canEquipWithMaxString(maxString, itemToEquip))
		return maxStringAppend(maxString, "equip " + itemToEquip);
	else
		return maxString;
}



string toString(ActionRecord ar) {
	if (ar.attack != false) return "attack!";
	if (ar.pickpocket != false) return "pickpocket!";
	if (ar.skillToUse != $skill[none]) return "use skill: " + ar.skillToUse;
	if (ar.itemToUse != $item[none]) return "use item: " + ar.itemToUse + ", item 2: " + ar.item2ToUse;
	return "empty action!";
}


boolean isEmptyAction(ActionRecord ar) {
	if (ar.attack != false) return false;
	if (ar.pickpocket != false) return false;
	if (ar.skillToUse != $skill[none]) return false;
	if (ar.itemToUse != $item[none]) return false;
	return true;
}


// returns true if the contents of the two ActionRecords are the same, i.e. they reference the same action
boolean isSameAction(ActionRecord one, ActionRecord two) {
	if (one.attack != two.attack) return false;
	if (one.pickpocket != two.pickpocket) return false;
	if (one.skillToUse != two.skillToUse) return false;
	if (one.itemToUse != two.itemToUse) return false;
	if (one.item2ToUse != two.item2ToUse) return false;
	return true;
}


// returns the HTML page that is the result of taking the given action -- must be in combat!
string takeAction(ActionRecord theAction) {
	if (theAction.attack)
		return attack();
	else if (theAction.pickpocket)
		return steal();
	else if (theAction.skillToUse != $skill[none])
		return smmRPUseSkill(theAction.skillToUse);
	else if (theAction.item2ToUse == $item[none])
		return throw_item(theAction.itemToUse);
	else
		return throw_items(theAction.itemToUse, theAction.item2ToUse);
}


string macroForAction(ActionRecord theAction) {
	if (theAction.attack)
		return "attack;";
	else if (theAction.pickpocket)
		return "pickpocket;";
	else if (theAction.skillToUse != $skill[none])
		return "skill " + theAction.skillToUse + ";";
	else if (theAction.item2ToUse == $item[none])
		return "use " + theAction.itemToUse + ";";
	else
		return "use " + theAction.itemToUse.to_int() + ", " + theAction.item2ToUse.to_int() + ";";
}

string macroForActions(ActionRecord [int] actions) {
	string rval;

	// order is important and the records might not have been inserted in order
	for i from 0 to count(actions) {
		ActionRecord action = actions[i];
// 		print("creating macro for action: " + toString(action));
		if (!isEmptyAction(action))
			rval += macroForAction(action);
	}
	return rval;
}


string equipStringForAction(ActionRecord theAction) {
	string rval;
	if (theAction.itemToUse != $item[none] && !theAction.itemToUse.combat) // assumes all non-combat items are equippable and all combat items are not equippable
		rval = "equip " + theAction.itemToUse;
	return rval;
}



// PRIORTY QUEUE STUFF


void printPSR(PrioritySkillRecord toPrint) {
	print("[" + toPrint.priority + "]" + toPrint.theSkill
		+ " with item " + toPrint.theItem + "@" + toPrint.meatCost
		+ (toPrint.theFamiliar==$familiar[none] ? "" : " from familiar "+toPrint.theFamiliar)
		+ ", " + toPrint.usesAvailable
		+ " uses, available now: " + toPrint.isAvailableNow);
}

void printPSRArray(PrioritySkillRecord [] arrayToPrint) {
	print("");
	foreach psrIndex, psrToPrint in arrayToPrint
		printPSR(psrToPrint);
}


boolean isEmpty(PrioritySkillRecord psr) {
	if (psr.theSkill != $skill[none]) return false;
	if (psr.theItem != $item[none]) return false;
	if (psr.theFamiliar != $familiar[none]) return false;
	if (psr.mpCost != 0) return false;
	if (psr.meatCost != 0) return false;
	if (psr.priority != 0.0) return false;
	if (psr.usesAvailable != 0) return false;

	return true;
}



// take the floor of the priority: the lowest of those goes first, ties are broken first by number of uses available, then by the fractional part of the priority
PrioritySkillRecord skillToUse(PrioritySkillRecord [] skillData, location aLocation, int maxPerTurnCost, PrioritySkillRecord [] excludedSkills) {
	boolean isInCombat = inCombat();
	print("skillToUse, in combat: " + isInCombat + ", location: " + aLocation + ", maxPerTurnCost: " + maxPerTurnCost);
// 	printPSRArray(skillData);
	PrioritySkillRecord psr;

	// start by getting the set of skills with the same lowest integer priority with usesAvailable > 0 and isAvailableNow
	PrioritySkillRecord [int] setOfSkillsSamePriority;
	int prioritySetIndex = 0;
	int lowestIntegerPriority = kMaxInt;
	foreach idx in skillData {
		psr = skillData[idx];
		psr = new PrioritySkillRecord(psr.theSkill, psr.theItem, psr.mpCost, psr.meatCost,
			psr.priority, smmRPAllowedSkillUses(psr.theSkill, psr.usesAvailable), psr.isAvailableNow,psr.theFamiliar);
		if (psr.theFamiliar!=$familiar[none] && psr.theFamiliar!=my_familiar()) continue;
		// Reject unusable enabling gear before ranking, so a blocked top choice
		// cannot hide a lower-priority skill that can actually be used.
		if (psr.theSkill!=$skill[none] && psr.theItem!=$item[none] && equipped_amount(psr.theItem)<1
			&& (isInCombat || available_amount(psr.theItem)<1 || !can_equip(psr.theItem)
				|| !canEquipWithExistingAutomatedDressup(psr.theItem))) continue;
		if (arrayContains(excludedSkills, psr)) {
			print("excluding " + psr.theSkill);
			continue;
		}
		if (truncate(psr.priority) == lowestIntegerPriority && psr.usesAvailable > 0 && psr.isAvailableNow) {
			setOfSkillsSamePriority[prioritySetIndex++] = psr;
		} else if (truncate(psr.priority) < lowestIntegerPriority && psr.usesAvailable > 0 && psr.isAvailableNow) {
			prioritySetIndex = 0;
			clear(setOfSkillsSamePriority);
			setOfSkillsSamePriority[prioritySetIndex++] = psr;
			lowestIntegerPriority = truncate(psr.priority);
		}
	}
	// should end up with a set of skills with the lowest integer priority and all available to use now
// 	printPSRArray(setOfSkillsSamePriority);

	// select the set of skills with the highest usesAvailable within the results so far
	PrioritySkillRecord [int] setOfSkillsSameUses;
	prioritySetIndex = 0;
	int highestAvailableUses = 0;
	foreach idx in setOfSkillsSamePriority {
		psr = setOfSkillsSamePriority[idx];
		if (psr.usesAvailable == highestAvailableUses) {
			setOfSkillsSameUses[prioritySetIndex++] = psr;
		} else if (psr.usesAvailable > highestAvailableUses) {
			prioritySetIndex = 0;
			clear(setOfSkillsSameUses);
			setOfSkillsSameUses[prioritySetIndex++] = psr;
			highestAvailableUses = psr.usesAvailable;
		}
	}
	// should end up with a set of skills with the lowest integer priority and highest usesAvailable
// 	printPSRArray(setOfSkillsSameUses);

	// select the skill with the highest fractional priority within the results so far
	PrioritySkillRecord [int] setOfSkillsLowestPriority;
	prioritySetIndex = 0;
	float lowestPriority = kMaxInt;
	foreach idx in setOfSkillsSameUses {
		psr = setOfSkillsSameUses[idx];
		if (psr.priority == lowestPriority) {
			setOfSkillsLowestPriority[prioritySetIndex++] = psr;
		} else if (psr.priority < lowestPriority) {
			prioritySetIndex = 0;
			clear(setOfSkillsLowestPriority);
			setOfSkillsLowestPriority[prioritySetIndex++] = psr;
			lowestPriority = psr.priority;
		}
	}

	print("skillToUse final recommendations:");
	printPSRArray(setOfSkillsLowestPriority);
	// choose one of the remaining and make sure we can use it
	int i = 0;
	while (i < count(setOfSkillsLowestPriority)) {
		psr = setOfSkillsLowestPriority[i];
		if (psr.theSkill == $skill[none] // no skill means we're prioritizing items that we don't have to equip, in which case, return the first one
			|| psr.theItem == $item[none] || equipped_amount(psr.theItem) > 0 // otherwise, make sure we can equip the item
			|| (!isInCombat && can_equip(psr.theItem) && canEquipWithExistingAutomatedDressup(psr.theItem)))
			break;
		i++;
	}

	// if all the recommended are invalid (mostly because we can't equip the item for
	// one reason or another -- not enough stats usually), add everything we got to the
	// existing excludeSkills and try again
// 	if(count(setOfSkillsLowestPriority) > 0 && i >= count(setOfSkillsLowestPriority)) {
// 		print("chosen item can't be equipped, trying again", "orange");
// 		foreach idx, psr in excludedSkills
// 			setOfSkillsLowestPriority[i++] = psr;
// 		return skillToUse(skillData, aLocation, maxPerTurnCost, setOfSkillsLowestPriority);
// 	}

	print("choosing number " + i);
	printPSR(setOfSkillsLowestPriority[i]);
	return setOfSkillsLowestPriority[i];
}

// how many banishes do we have available right now? the fact that a banish is already in use doesn't matter
int skillsAvailable(PrioritySkillRecord [] priorityData, int maxCost) {
	int rval;
	foreach idx, psr in priorityData {
		if (psr.theFamiliar!=$familiar[none] && psr.theFamiliar!=my_familiar()) continue;
		int allowedUses = smmRPAllowedSkillUses(psr.theSkill, psr.usesAvailable);
		if (psr.isAvailableNow && (maxCost >= psr.meatCost)) {
			// some records use kMaxInt rather than kUnlimitedUses for "unlimited": count either as one
			// so the total can't overflow, and never let a negative count subtract from it
			if (allowedUses >= kUnlimitedUses)
				rval++;
			else if (allowedUses > 0)
				rval += allowedUses;
		}
	}
	return rval;
}


int skillsAvailable(PrioritySkillRecord [] priorityData) {
	return skillsAvailable(priorityData, kMaxInt);
}

PrioritySkillRecord topPriority(PrioritySkillRecord [] priorityData) {
	PrioritySkillRecord [] excludedData;
	PrioritySkillRecord topPri = skillToUse(priorityData, $location[none], kMaxInt, excludedData);
	assert(!isEmpty(topPri), "topPriority: no top priority returned!");
	return topPri;
}



void printPR(PriorityRecord toPrint) {
	print("[" + toPrint.priority + "]" + toPrint.maximizeString
		+ " with cli script: " + toPrint.cliExecuteString + "@"
		+ " with combat script: " + toPrint.customCombatString + "@" + toPrint.meatCost
		+ ", " + toPrint.usesAvailable
		+ " uses, available now: " + toPrint.isAvailableNow);
}

void printPRArray(PriorityRecord [] arrayToPrint) {
	print("");
	foreach prIndex, prToPrint in arrayToPrint
		printPR(prToPrint);
}



PriorityRecord skillToUse(PriorityRecord [] skillData, location aLocation, int maxPerTurnCost, PriorityRecord [] excludedSkills) {
	boolean isInCombat = inCombat();
	print("skillToUse, in combat: " + isInCombat + ", location: " + aLocation + ", maxPerTurnCost: " + maxPerTurnCost);
// 	printPSRArray(skillData);
	PriorityRecord psr;

	// start by getting the set of skills with the same lowest integer priority with usesAvailable > 0 and isAvailableNow
	PriorityRecord [int] setOfSkillsSamePriority;
	int prioritySetIndex = 0;
	int lowestIntegerPriority = kMaxInt;
	foreach idx in skillData {
		psr = skillData[idx];
		if (arrayContains(excludedSkills, psr)) {
			print("excluding " + psr.maximizeString);
			continue;
		}
		if (truncate(psr.priority) == lowestIntegerPriority && psr.usesAvailable > 0 && psr.isAvailableNow) {
			setOfSkillsSamePriority[prioritySetIndex++] = psr;
		} else if (truncate(psr.priority) < lowestIntegerPriority && psr.usesAvailable > 0 && psr.isAvailableNow) {
			prioritySetIndex = 0;
			clear(setOfSkillsSamePriority);
			setOfSkillsSamePriority[prioritySetIndex++] = psr;
			lowestIntegerPriority = truncate(psr.priority);
		}
	}
	// should end up with a set of skills with the lowest integer priority and all available to use now
// 	printPRArray(setOfSkillsSamePriority);

	// select the set of skills with the highest usesAvailable within the results so far
	PriorityRecord [int] setOfSkillsSameUses;
	prioritySetIndex = 0;
	int highestAvailableUses = 0;
	foreach idx in setOfSkillsSamePriority {
		psr = setOfSkillsSamePriority[idx];
		if (psr.usesAvailable == highestAvailableUses) {
			setOfSkillsSameUses[prioritySetIndex++] = psr;
		} else if (psr.usesAvailable > highestAvailableUses) {
			prioritySetIndex = 0;
			clear(setOfSkillsSameUses);
			setOfSkillsSameUses[prioritySetIndex++] = psr;
			highestAvailableUses = psr.usesAvailable;
		}
	}
	// should end up with a set of skills with the lowest integer priority and highest usesAvailable
// 	printPRArray(setOfSkillsSameUses);

	// select the skill with the highest fractional priority within the results so far
	PriorityRecord [int] setOfSkillsLowestPriority;
	prioritySetIndex = 0;
	float lowestPriority = kMaxInt;
	foreach idx in setOfSkillsSameUses {
		psr = setOfSkillsSameUses[idx];
		if (psr.priority == lowestPriority) {
			setOfSkillsLowestPriority[prioritySetIndex++] = psr;
		} else if (psr.priority < lowestPriority) {
			prioritySetIndex = 0;
			clear(setOfSkillsLowestPriority);
			setOfSkillsLowestPriority[prioritySetIndex++] = psr;
			lowestPriority = psr.priority;
		}
	}

	print("skillToUse final recommendations:");
	printPRArray(setOfSkillsLowestPriority);
	// choose one of the remaining
	int i = 0;
	while (i < count(setOfSkillsLowestPriority)) {
		psr = setOfSkillsLowestPriority[i];
		// one-off actions such as sneaks have no duration: compare their whole cost
        if (psr.meatCost / max(1, psr.duration) <= maxPerTurnCost) {
            print("choosing number " + i);
            printPR(setOfSkillsLowestPriority[i]);
            return setOfSkillsLowestPriority[i];
        }
		i++;
	}

	// if all the recommended are invalid (mostly because we can't equip the item for
	// one reason or another -- not enough stats usually), add everything we got to the
	// existing excludeSkills and try again
	if(count(setOfSkillsLowestPriority) > 0) {
 		print("highest priority items are too expensive, excluding them and trying again", "orange");
        // add the existing excluded skills to the new set
        i = count(setOfSkillsLowestPriority);
 		foreach idx, psr in excludedSkills
 			setOfSkillsLowestPriority[i++] = psr;
 		return skillToUse(skillData, aLocation, maxPerTurnCost, setOfSkillsLowestPriority);
	}

	print("no available skill", "red");
	print("current search data:");
	printPRArray(skillData);
	print("excluded skills:");
	printPRArray(excludedSkills);
	return new PriorityRecord();
}

// how many banishes do we have available right now? the fact that a banish is already in use doesn't matter
int skillsAvailable(PriorityRecord [] priorityData, int maxCost) {
	int rval;
	foreach idx, psr in priorityData {
		if (psr.isAvailableNow && (maxCost >= psr.meatCost)) {
			if (psr.usesAvailable == kUnlimitedUses)
				rval++;
			else
				rval += psr.usesAvailable;
		}
	}
	return rval;
}


int skillsAvailable(PriorityRecord [] priorityData) {
	return skillsAvailable(priorityData, kMaxInt);
}

PriorityRecord topPriority(PriorityRecord [] priorityData) {
	PriorityRecord [] excludedData;
	return skillToUse(priorityData, $location[none], kMaxInt, excludedData);
}



// -------------------------------------
// OUTFIT UTILITIES
// -------------------------------------


boolean haveOutfit(string outfitName) {
// 	print("checking outfit name: " + outfitName, "green");
	boolean rval = false;
	if (outfitName.starts_with("_")) {
		string prop = get_property(kSavedOutfitKeyPrefix + outfitName);
// 		rval = get_property(kSavedOutfitKeyPrefix + outfitName) != "";
		rval = prop != "" && !prop.contains_text(",");
	}
	else
		rval = have_outfit(outfitName);

	print("haveOutfit " + outfitName + ": " + rval, rval ? "green" : "orange");
	return rval;
}



void saveEquippedFamiliar(string outfitName) {
	set_property(kSavedFamiliarKeyPrefix + outfitName, my_familiar());
	set_property(kSavedFamiliarEquipKeyPrefix + outfitName, equipped_item($slot[familiar]));
}

void saveEquippedFamiliar() {
	saveEquippedFamiliar("Backup");
}


void saveOutfit(string outfitName, string outfitString) {
	assert(outfitName != "" && outfitString != "", "saveOutfit: bad params, outfitName: " + outfitName + "; outfitString: " + outfitString);
	print("Saving outfit named: " + outfitName, "blue");
	print(outfitString);

	// use the built-in facility for outfits that aren't meant to be used internally (i.e. those that start with an underscore)
	if (!outfitName.starts_with("_")) {
		cli_execute("outfit save " + outfitName);
	}

	set_property(kSavedOutfitKeyPrefix + outfitName, outfitString);
	saveEquippedFamiliar(outfitName);
}

void saveOutfit(string outfitName) {
	string outfitString = logEquipmentString(true);
	saveOutfit(outfitName, outfitString);
}

void saveOutfit() {
	saveOutfit("Backup");
}


boolean restoreEquippedFamiliar(string outfitName) {
	familiar theFamiliar = to_familiar(get_property(kSavedFamiliarKeyPrefix + outfitName));
	if (my_familiar() != theFamiliar)
		if (!use_familiar(theFamiliar))
			return false;

	item familiarEquipment = to_item(get_property(kSavedFamiliarEquipKeyPrefix + outfitName));
	if (equipped_item($slot[familiar]) != familiarEquipment) {
		fullAcquire(familiarEquipment);
		if (equip(familiarEquipment))
			return true;
		return false;
	}
	return true;
}

boolean restoreEquippedFamiliar() {
	return restoreEquippedFamiliar("");
}


// restore an outfit using the built-in outfit system iff the outfit name does not start with "_" underscore
// if it does start with underscore, will use the property database to store the outfit and re-equip one piece at a time.
boolean restoreOutfit(boolean restoreFamiliar, string outfitName) {
	assert(haveOutfit(outfitName), "restoreOutfit: we don't have outfit '" + outfitName + "' to restore!");

	string outfitPiecesString = get_property(kSavedOutfitKeyPrefix + outfitName);
	print("restoreOutfit: " + outfitName + ", restoring familiar: " + restoreFamiliar, "blue");
	print(outfitPiecesString, "green");

	boolean rval = true;

	// parse the outfit pieces we need to be wearing from the saved outfitName property
	item [slot] outfitPieces;
	if (outfitName.starts_with("_")) {
		foreach idx, pieceString in outfitPiecesString.split_string("\t") {
			string [] pieces = pieceString.split_string(": ");
			if (count(pieces) < 2) {
				print("problem parsing: " + pieceString);
				continue;
			}
			if (pieces[1] == "none") continue; // some slots will have no item equipped
			if (pieces[0].starts_with("fam")) continue; // ignore saved familiar (fam will be done by restoreEquippedFamiliar)

			slot theSlot = pieces[0].to_slot();
			item theEquipment = pieces[1].to_item();

			assert(theEquipment != $item[none] && theSlot != $slot[none], "restoreOutfit: something wrong with item: " + pieces[1] + " in slot: " + pieces[0]);
			outfitPieces[theSlot] = theEquipment;
		}
	} else
		outfitPieces = slotted_outfit_pieces(outfitName);

	// count the number of each item we need
	int [item] itemCount;
	foreach aSlot, doodad in outfitPieces
		itemCount[doodad]++;

	// calc the difference between what we are wearing and what we want to wear
	int [item] needed;
	foreach doodad, amt in itemCount {
		if (equipped_amount(doodad) < amt) {
			needed[doodad] = amt - equipped_amount(doodad);
		}
	}

	// acquire each piece
	foreach doodad, amt in needed {
		if (fullAcquire(doodad, amt) < amt) {
			rval = false;
			print("restoreOutfit: could not acquire " + amt + " X " + doodad + "!!!", "orange");
		}
	}

	if (outfitName.starts_with("_") || !cli_execute("outfit " + outfitName)) {
		// equip one piece at a time
		foreach aSlot, anItem in outfitPieces {
			if (can_equip(anItem) && have_item(anItem) && equipped_amount(anItem) < itemCount[anItem])
				equip(anItem, aSlot);
		}
	}

	if (restoreFamiliar)
		rval = restoreEquippedFamiliar(outfitName) && rval; // order is important with short-circuiting

	return rval;
}

boolean restoreOutfit(string outfitName) {
	return restoreOutfit(true, outfitName);
}

boolean restoreOutfit() {
	return restoreOutfit("Backup");
}


void clearSavedFamiliar(string outfitName) {
	set_property("_" + outfitName + "_savedFamiliar", "");
	set_property("_" + outfitName + "_savedFamiliarEquipment", "");
}

void clearSavedFamiliar() {
	clearSavedFamiliar("");
}


void wearDefaultOutfit() {
	cli_execute("outfit " + kDefaultOutfit);
}



int fullnessRoom() {
	return fullness_limit() - my_fullness();
}


int inebrietyRoom() {
	return inebriety_limit() - my_inebriety();
}


int spleenRoom() {
	return spleen_limit() - my_spleen_use();
}


boolean isOverdrunk() {
	return my_inebriety() > inebriety_limit();
}


// returns true if we're max'ed out on food and drink
// if checkSpleen is true, check we have at least 5 spleen to recover from overdrinking fermented pickle juice
boolean readyToOverdrink(boolean checkSpleen) {
	int myLimit = inebriety_limit();
	if (my_familiar() == $familiar[Stooper]) myLimit--;

	if (my_inebriety() != myLimit && my_inebriety() != myLimit + 1) return false;
	if (my_fullness() != fullness_limit()) return false;
	if (checkSpleen && my_spleen_use() < 5) return false;

	return true;
}


// returns true if we have yet to drink 1 drunkenness for the stooper
boolean isStooperPending() {
	boolean haveStooper = my_familiar() == $familiar[Stooper];
	return (haveStooper && my_inebriety() < inebriety_limit()) || (!haveStooper && my_inebriety() <= inebriety_limit());
}



// returns the number of UNBANISHED monsters at aLocation.
// if get_all is false, only monsters with a positive appearance rate will be counted
// (which means bosses and monsters in NCs are excluded)
int number_monsters(location aLocation, boolean get_all) {
	float [monster] monster_map = appearance_rates(aLocation);
	int total_monsters = 0;
	foreach m in monster_map {
		if ((m != $monster[none]) && (get_all || (monster_map[m] > 0))) {
			total_monsters++;
		}
	}
	return total_monsters;
}


// does the given location have the given monster?
boolean contains_monster(location aLocation, monster a_monster) {
	monster [int] monster_map = get_monsters(aLocation);
	foreach i in monster_map
		if (monster_map[i] == a_monster) return true;
	return false;
}



// returns the number of the step or stage of the quest represented by questPropertyName #quest tracking preferences
// "unstarted" state returns -1, "started" returns 0, "finished" returns kMaxInt
int questStage(string questPropertyName, string stage) {
	if (stage == "unstarted") return -1;
	if (stage == "started") return 0;
	if (stage == "finished") return kMaxInt;
	if (stage == "") abort("questStage: no stage for " + questPropertyName);
	return stage.substring(4).to_int();
}

int questStage(string questPropertyName) {
	return questStage(questPropertyName, get_property(questPropertyName));
}



string raw_quest_log_string = "";
string get_quest_log() {
	if (raw_quest_log_string == "") {
		raw_quest_log_string = visit_url("/questlog.php?which=7", true, false);
	}
	return raw_quest_log_string;
}

string [string] quest_log_entries;
string [string] parse_quest_log() {
	if (count(quest_log_entries) == 0) {
		string page = get_quest_log();
		matcher aMatcher = create_matcher("<b>([^>]+)</b><br>(.+?)<p>", page);
		while (find(aMatcher)) {
			string quest_name = group(aMatcher, 1);
			string quest_text = group(aMatcher, 2);
			quest_log_entries[quest_name] = quest_text;
		}
	}

	return quest_log_entries;
}

void clear_quest_log_cache() {
	raw_quest_log_string = "";
	clear(quest_log_entries);
}

// returns the quest text for the given quest
string quest(string quest) {
	return parse_quest_log()[quest];
}

boolean is_on_quest(string quest) {
	return parse_quest_log() contains quest;
}

void print_quest(string quest_name) {
	print_html("<b>" + quest_name + ": </b>" + quest(quest_name));
}

void print_quest_log() {
	string [string] quest_log_entries = parse_quest_log();
	foreach quest in quest_log_entries {
		print_html("<b>" + quest + ": </b>" + quest_log_entries[quest]);
	}
}



boolean isUnlocked(location aLocation) {
	switch (aLocation) {
		// guild
		case $location[The "Fun" House]:
			return questStage("questG04Nemesis") >= 5;

		case $location[The Fungal Nethers]:
			return questStage("questG04Nemesis") >= 12;

		case $location[Belowdecks]:
			return questStage("questM12Pirate") > 6;
		case $location[The Poop Deck]:
			return questStage("questM12Pirate") >= 6;
		case $location[The F'c'le]:
			return questStage("questM12Pirate") >= 5;

		case $location[Cobb's Knob Menagerie, Level 1]:
		case $location[Cobb's Knob Menagerie, Level 2]:
		case $location[Cobb's Knob Menagerie, Level 3]:
			return have_item($item[Cobb's Knob Menagerie key]);
		case $location[The Knob Shaft]:
		case $location[Cobb's Knob Laboratory]:
			return have_item($item[Cobb's Knob lab key]);

		case $location[Tower Ruins]:
			return questStage("questG03Ego") >= 2;

		// Underwater
		case $location[The Dive Bar]:
			return "mapToTheDiveBarPurchased".get_property().to_boolean();
		case $location[Anemone Mine]:
			return "mapToAnemoneMinePurchased".get_property().to_boolean();
		case $location[The Marinara Trench]:
			return "mapToTheMarinaraTrenchPurchased".get_property().to_boolean();

		// Elemental International Airport
		case $location[The Deep Dark Jungle]:
		case $location[The Mansion of Dr. Weirdeaux]:
		case $location[The Secret Government Laboratory]:
		case $location[The Mouldering Mansion]:
		case $location[The Rogue Windmill]:
		case $location[The Stately Pleasure Dome]:
		case $location[The Fun-Guy Mansion]:
		case $location[Sloppy Seconds Diner]:
		case $location[The Sunken Party Yacht]:
		case $location[Barf Mountain]:
		case $location[Pirates of the Garbage Barges]:
		case $location[The Toxic Teacups]:
		case $location[Uncle Gator's Country Fun-Time Liquid Waste Sluice]:
		case $location[The Ice Hotel]:
		case $location[VYKEA]:
		case $location[The Ice Hole]:
		case $location[The SMOOCH Army HQ]:
		case $location[The Velvet / Gold Mine]:
		case $location[LavaCo&trade; Lamp Factory]:
		case $location[The Bubblin' Caldera]:
			return false;

		case $location[The Red Queen's Garden]:
			return have_effect($effect[Down the Rabbit Hole]) > 0;

		case $location[Domed City of Ronaldus]:
		case $location[Domed City of Grimacia]:
		case $location[Hamburglaris Shield Generator]:
			return have_effect($effect[Transpondent]) > 0;
	}

	return true;
}


// prints useful info for the location we're about to adventure in
// only prints the info once per day per location
void notesForLocation(location aLocation) { // location notes locationnotes
	string doOnceProperty = "_smm.DoOnceNotesForLocation" + aLocation;
	boolean doneOnce = to_boolean(get_property(doOnceProperty));

	string [location] notes = {
		$location[The Fungal Nethers] : "can OLFACT angry fungus",
		$location[Thugnderdome] : "can OLFACT gnarly and gnasty gnome",
		$location[8-bit realm] : "can OLFACT blooper",
		$location[The Haunted Library] : "can OLFACT writing desk",
		$location[The Defiled Niche] : "can OLFACT dirty old lihc",
		$location[The Goatlet] : "can OLFACT dairy goat",
		$location[Twin Peak] : "can OLFACT topiary",
		$location[The Hidden Temple] : "can OLFACT sheep",
		$location[The Haunted Wine Cellar] : "can OLFACT possessed wine rack",
		$location[The Haunted Laundry Room] : "can OLFACT cabinet",
		$location[The Haunted Boiler Room] : "can OLFACT boiler",
		$location[The Penultimate Fantasy Airship] : "can OLFACT healer",
		$location[Belowdecks] : "can OLFACT gaudy pirate",
		$location[The Hidden Bowling Alley] : "can OLFACT bowler pygmy",
		$location[The Middle Chamber] : "can OLFACT tomb rat",
		$location[The Battlefield (Hippy Uniform)] : "can OLFACT sorority operator",

		$location[The Haunted Laundry Room] : "can get INVISIBLE STRING for use with li'l ghost costume",
		$location[The Haunted Storage Room] : "can get_all INVISIBLE SEAM RIPPER for use with li'l ghost costume",
		$location[Lair of the Ninja Snowmen] : "can get INVISIBLE SEAM RIPPER for use with li'l ghost costume",
	};

	print("\n\nAdventuring at: " + aLocation, "blue");
	if (notes[aLocation] != "" && !doneOnce) {
		print(notes[aLocation], "blue");
		int times = 3;
		repeat {
			waitq(5);
			print(notes[aLocation], "blue");
			times--;
		} until (times == 0);
	}

	set_property(doOnceProperty, "true");
}



boolean is_pvpable(item thing) {
	return thing.tradeable && thing.discardable && !thing.gift && !thing.quest;
}


// closet any items valued greater than expensiveValue
// WARNING: will store items that are potentially useful in combat
void store_pvp() {
	int expensiveValue = 400;

	int [item] inventory = get_inventory();
	batch_open();
	foreach it in inventory {
		if(is_pvpable(it) && get_price(it, 3) > expensiveValue) {
			print_html("storing: " + item_amount(it) + " " + it + "@" + get_price(it, 3));
			put_closet(item_amount(it), it);
		}
	}
	batch_close();
}

void stow_pvpable_items() {
	if (hippy_stone_broken()) {
		store_pvp();
	}
}


int pvpVictories(boolean printList) {
	int rval;
	foreach idx, aVictory in split_string(get_property("currentPvpVictories"), ",") {
		rval++;
		cprint(printList, aVictory);
	}
	return rval;
}


// [80]The Valley of Rof L'm Fao@8503
// [113]The Haunted Pantry@6233
// [353]The Degrassi Knoll Gym@3987
// [172]The Purple Light District@22788
// [166]A Maze of Sewer Tunnels@3895
location kAutumnatonLocation = "smm.AutumnatonLocation".get_property() == "" ? $location[The Copperhead Club] : "smm.AutumnatonLocation".get_property().to_location();




// -------------------------------------
// DISPLAY CASE UTILITIES
// -------------------------------------


string rawDisplayCase() {
	return visit_url("/displaycollection.php?who=" + my_id(), true, false);
}


int [item] shelfItems(string pageString, string shelfName) {
	int [item] rval;

	matcher shelfMatcher = create_matcher("<table.+?(shelf[0-9]+).+?" + shelfName + ".+?(shelf[0-9]+)(.+?)</table>", pageString);
	find(shelfMatcher);
	string shelfId = group(shelfMatcher, 1);
	string shelfPage = group(shelfMatcher, 3);

	matcher listMatcher = create_matcher("<td valign=center><b>(.*?)</b> ?\\(?([0-9,]*)\\)?</td>", shelfPage);
	while (find(listMatcher)) {
		item anItem = group(listMatcher, 1).to_item();
		int itemAmount = to_int(group(listMatcher, 2));
		rval[anItem] = itemAmount;
	}

	return rval;
}

int [item] shelfItems(string shelfName) {
	return shelfItems(rawDisplayCase(), shelfName);
}


int shelfItemCount(string pageName, string shelfName) {
	return count(shelfItems(pageName, shelfName));
}

int shelfItemCount(string shelfName) {
	return shelfItemCount(rawDisplayCase(), shelfName);
}


string [] shelves() {
	string [int] rval;
	string pageString = rawDisplayCase();
	matcher shelfMatcher = create_matcher("shelf([\\d]+)\\\"\\);\\\' class=nounder><font color=white>([\\w ]+?)</font>", pageString);
	while (find(shelfMatcher)) {
		int shelfNumber = to_int(group(shelfMatcher, 1));
		string shelfName = group(shelfMatcher, 2);
		rval[shelfNumber] = shelfName;
	}
	return rval;
}

int [string] shelvesByItemCount() {
	int [string] rval;
	string pageString = rawDisplayCase();
	matcher shelfMatcher = create_matcher("shelf([\\d]+)\\\"\\);\\\' class=nounder><font color=white>([\\w ]+?)</font>", pageString);
	while (find(shelfMatcher)) {
		int shelfNumber = to_int(group(shelfMatcher, 1));
		string shelfName = group(shelfMatcher, 2);

		rval[shelfName] = shelfItemCount(pageString, shelfName);
	}
	return rval;
}



int countTop10(int [int, string] top10List) {
	int totalCount = 0;
	foreach rank, name, num in top10List {
		totalCount++;
	}
	return totalCount;
}


// ensure there are 10 or 11 entries and that the ranks go non-decreasing sequentially from 1
boolean isValidTop10List(int [int, string] top10List) {
	int followRank = 1;
	int ties = 0;
	int totalCount = 0;
	foreach rank, name, num in top10List {
		totalCount++;
// 		print("totalCount: " + totalCount + ", followRank: " + followRank + ", ties: " + ties + ", rank: " + rank + ", name: " + name + ", num: " + num);
		// sequential order
		if (rank == followRank) {
			followRank++;
			continue;
		}
		// same rank as last, i.e. a tie
		if (rank == followRank - 1) {
			ties++;
			continue;
		}
		// the rank after a number of ties
		if (ties > 0 && followRank + ties == rank) {
			ties = 0;
			followRank = rank + 1;
			continue;
		}
		return false;
	}

	if (totalCount < 1) // if we found 1, we found a top 10 list
		return false;

	return true;
}


// returns the value of the given index without having to dereference the string
int amountAtRank(int [int, string] aCollection, int aRank) {
    assert(isValidTop10List(aCollection), "amountAtRank: not a valid top 10 list");
	int totalCount = 0;
	foreach rank, name, num in aCollection {
		totalCount++;
		if (totalCount == aRank)
			return num;
	}
	abort("could not find amount at rank " + aRank);
	return 0;
}


string nameAtRank(int [int, string] aCollection, int aRank) {
    assert(isValidTop10List(aCollection), "nameAtRank: not a valid top 10 list");
	int totalCount = 0;
	foreach rank, name, num in aCollection {
		totalCount++;
		if (totalCount == aRank)
			return name;
	}
	abort("could not find name at rank " + aRank);
	return 0;
}


int rank1Amount(int [int, string] top10List) {
    assert(isValidTop10List(top10List), "rank1Amount: not a valid top 10 list");
	return amountAtRank(top10List, 1);
}

// strictly misnamed: returns the amount at the lowest rank, even if there are fewer than 10 in the top 10
int rank10Amount(int [int, string] top10List) {
    assert(isValidTop10List(top10List), "rank10Amount: not a valid top 10 list");
	int rank = 10;
	int top10Count = countTop10(top10List);
	if (top10Count < 10) {
		rank = top10Count;
	}
	return amountAtRank(top10List, rank);
}

IntRange collectionRange(int [int, string] top10List) {
    assert(isValidTop10List(top10List), "collectionRange: not a valid top 10 list");
	IntRange rval;
	rval.top = rank1Amount(top10List);
	rval.bottom = rank10Amount(top10List);
	return rval;
}


// returns true if the amount of the given item in our display case is in the top 10
boolean in_top10(item anItem, int [int, string] top10List) {
    assert(isValidTop10List(top10List), "in_top10: not a valid top 10 list");
	return display_amount(anItem) >= rank10Amount(top10List);
}


string toStringCompact(int [int, string] top10List) {
    assert(isValidTop10List(top10List), "toStringCompact: not a valid top 10 list");
	string rval;
	foreach rank, name, num in top10List {
		rval += rank + ". " + name + ": " + num + ", ";
	}
	return rval;
}

string toString(int [int, string] top10List) {
    assert(isValidTop10List(top10List), "toString: not a valid top 10 list");
	string rval;
	foreach rank, name, num in top10List {
		rval += rank + ". " + name + ": " + num + "</br>\n";
	}
	return rval;
}

void printTop10List(int [int, string] top10List) {
    assert(isValidTop10List(top10List), "printTop10List: not a valid top 10 list");
	print_html(toString(top10List));
}


// The current wiki renders Museum rankings as a Collection list. Keep the legacy
// formats as fallbacks for older pages and the original collection database.
int [int, string] parseCollectionPage(string pageString) {
	int [int, string] top10List;
	matcher collection = create_matcher("(?is)<div\\b[^>]*class=['\"][^'\"]*\\bcollection\\b[^'\"]*['\"][^>]*>(.*?)</div>", pageString);
	if (find(collection)) {
		matcher entries = create_matcher("(?is)<li\\b[^>]*>(.*?)</li>", group(collection, 1));
		while (find(entries)) {
			string entry = entity_decode(replace_all(create_matcher("(?s)<[^>]*>", group(entries, 1)), ""));
			matcher row = create_matcher("^\\s*(🥇|🥈|🥉|#[0-9]+):\\s*(.*?)\\s*\\(#[0-9]+\\)\\s*-\\s*([0-9,]+)\\s*$", entry);
			if (!find(row)) {
				clear(top10List);
				return top10List;
			}
			string label = group(row, 1);
			int rank = label == "🥇" ? 1 : label == "🥈" ? 2 : label == "🥉" ? 3 : substring(label, 1).to_int();
			string name = group(row, 2);
			string amount = group(row, 3).replace_string(",", "");
			top10List[rank, name] = amount.to_int();
		}
		return top10List;
	}
	matcher rows = create_matcher("<tr><td bgcolor=\"white\" align=\"center\" valign=\"center\"><b>([0-9]+)</b></td>.*?<b>([^<]*)</b>.*?<b>([0-9,]+)</b></td></tr>", pageString);
	while (find(rows))
		top10List[group(rows, 1).to_int(), group(rows, 2)] = group(rows, 3).replace_string(",", "").to_string().to_int();
	if (!isValidTop10List(top10List)) {
		clear(top10List);
		rows = create_matcher("([1-9]0?)\\. <a href=['\"][^'\"]*['\"]>(.*?) - ([0-9,]+)</a>", pageString);
		while (find(rows))
			top10List[group(rows, 1).to_int(), group(rows, 2)] = group(rows, 3).replace_string(",", "").to_string().to_int();
	}
	return top10List;
}

// Museum is the current source behind the wiki's Collection section. Its item
// page also works for clients that receive HTTP 403 from the wiki.
int [int, string] parseMuseumCollectionPage(string pageString) {
	int [int, string] top10List;
	matcher rows = create_matcher("(?is)<tr\\b[^>]*>(.*?)</tr>", pageString);
	while (find(rows)) {
		string row = group(rows, 1);
		if (!contains_text(row, "href=\"/player/"))
			continue;
		row = replace_all(create_matcher("(?is)<style\\b[^>]*>.*?</style>", row), "");
		matcher cells = create_matcher("(?is)<td\\b[^>]*>(.*?)</td>", row);
		string [int] values;
		int idx;
		while (find(cells)) {
			string text = entity_decode(replace_all(create_matcher("(?s)<[^>]*>", group(cells, 1)), ""));
			values[idx++] = replace_all(create_matcher("^\\s+|\\s+$", text), "");
		}
		if (idx < 3) {
			clear(top10List);
			return top10List;
		}
		string label = values[0];
		int rank = label == "🥇" ? 1 : label == "🥈" ? 2 : label == "🥉" ? 3 : label.starts_with("#") && length(label) > 1 ? substring(label, 1).to_int() : 0;
		string amount = values[2].replace_string(",", "");
		if (rank < 1 || !amount.is_integer() || amount.to_int() < 1) {
			clear(top10List);
			return top10List;
		}
		// Museum puts tied players in one row: one entry per player, so that
		// entry N really is the Nth-best collection. Keep 11 entries (ten other
		// players plus possibly us) so the top-ten threshold is known even when
		// we are in the list; a big tie is cut there, but never cuts us out.
		if (countTop10(top10List) >= 11)
			break;
		cells = create_matcher("(?is)<td\\b[^>]*>(.*?)</td>", row);
		find(cells); find(cells);
		matcher players = create_matcher("(?is)href=\"/player/[0-9]+\"[^>]*>(.*?)</a>", group(cells, 1));
		while (find(players)) {
			string name = entity_decode(replace_all(create_matcher("(?s)<[^>]*>", group(players, 1)), ""));
			name = replace_all(create_matcher("^\\s+|\\s+$", name), "");
			if (name != "" && (countTop10(top10List) < 11 || isMe(name)))
				top10List[rank, name] = amount.to_int();
		}
	}
	return top10List;
}

// ---------------------------------------------------------------- Museum ranking store
// Every Museum answer is kept in data/smm-museum-ranks-<player id>.txt and
// reused until "dc refresh" comes round to that item again (oldest first). All
// Museum requests go through smmMuseumFetch, which counts them for reporting;
// there is no daily limit.
record SmmMuseumEntry {
	int checked;   // when the Museum was asked, in seconds since 1970
	int holders;   // players with at least one copy on display
	int mine;      // our count on that page
	int my_rank;   // our rank on that page, 0 when we are not listed
	string list;   // toStringCompact of the first 11 entries, "-" when nobody has it
};
SmmMuseumEntry [int] smmMuseumStore;
boolean smmMuseumStoreLoaded;

string smmMuseumStoreFile() { return "smm-museum-ranks-" + my_id() + ".txt"; }

void smmMuseumStoreLoad() {
	if (smmMuseumStoreLoaded) return;
	smmMuseumStoreLoaded = true;
	file_to_map(smmMuseumStoreFile(), smmMuseumStore);
}

boolean smmMuseumStored(item it) {
	smmMuseumStoreLoad();
	return smmMuseumStore contains it.to_int();
}

SmmMuseumEntry smmMuseumEntry(item it) {
	SmmMuseumEntry none;
	return smmMuseumStored(it) ? smmMuseumStore[it.to_int()] : none;
}

int smmMuseumNow() { return now_to_int() / 1000; }

// Whole days since the stored ranking was fetched; -1 when there is none.
int smmMuseumAgeDays(item it) {
	return smmMuseumStored(it) ? max(0, (smmMuseumNow() - smmMuseumStore[it.to_int()].checked) / 86400) : -1;
}

// The stored list; empty when there is no entry or nobody displays the item.
int [int, string] smmMuseumStoredList(item it) {
	int [int, string] ranks;
	if (!smmMuseumStored(it)) return ranks;
	matcher cached = create_matcher("([0-9]+)\\. (.*?): ([0-9]+), ", smmMuseumStore[it.to_int()].list);
	while (find(cached)) ranks[group(cached, 1).to_int(), group(cached, 2)] = group(cached, 3).to_int();
	if (!isValidTop10List(ranks)) clear(ranks);
	return ranks;
}

// True when the Museum told us nobody displays the item: one copy is then #1.
boolean smmMuseumNobodyHas(item it) {
	return smmMuseumStored(it) && smmMuseumStore[it.to_int()].holders == 0;
}

// Museum requests made today, for reporting only: there is no daily limit.
// The counter starts with "_", so Mafia clears it at rollover.
int smmMuseumLookupsUsed() { return get_property("_smm.museumLookupsUsed").to_int(); }
// Kept for scripts that still ask; lookups are no longer limited.
int smmMuseumLookupLimit() { return 1000000; }
int smmMuseumLookupsLeft() { return 1000000; }

// Reads a Museum item page. checked stays 0 when the page was not understood.
SmmMuseumEntry smmMuseumParseEntry(string pageString) {
	SmmMuseumEntry entry;
	if (!contains_text(pageString, "Museum ::") || contains_text(pageString, "Museum :: Unknown item")) return entry;
	int [int, string] ranks = parseMuseumCollectionPage(pageString);
	string me = "/player/" + my_id() + "\"";
	matcher rows = create_matcher("(?is)<tr\\b[^>]*>(.*?)</tr>", pageString);
	while (find(rows)) {
		string row = group(rows, 1);
		if (!contains_text(row, "href=\"/player/")) continue;
		if (my_id() != "" && contains_text(row, me)) {
			entry.my_rank = entry.holders + 1; // everyone counted so far has strictly more
			row = replace_all(create_matcher("(?is)<style\\b[^>]*>.*?</style>", row), "");
			matcher cells = create_matcher("(?is)<td\\b[^>]*>(.*?)</td>", row);
			if (find(cells) && find(cells) && find(cells))
				entry.mine = replace_all(create_matcher("(?s)<[^>]*>|[,\\s]", group(cells, 1)), "").to_int();
		}
		matcher players = create_matcher("href=\"/player/", row);
		while (find(players)) entry.holders += 1;
	}
	if (!isValidTop10List(ranks)) {
		if (entry.holders > 0 || !contains_text(pageString, "No-one has this item")) return entry;
		entry.list = "-";
	} else
		entry.list = toStringCompact(ranks);
	entry.checked = smmMuseumNow();
	return entry;
}

// Every museum.loathers.net request: a second apart across the scripts of this
// KoLmafia session (_smm.museum.last), and never retried by KoLmafia.
string smmMuseumVisit(int id) {
	return smmExternalVisit("https://museum.loathers.net/item/" + id, "_smm.museum.last");
}

// One Museum request for one item, counted in today's total. False when the
// page was not understood; the stored entry is then
// left as it was. Re-reads the file before writing so that two scripts running
// in turn do not drop each other's entries.

boolean smmMuseumFetch(item it) {
	if (it == $item[none]) return false;
	set_property("_smm.museumLookupsUsed", smmMuseumLookupsUsed() + 1);
	SmmMuseumEntry entry = smmMuseumParseEntry(smmMuseumVisit(it.to_int()));
	if (entry.checked == 0) return false;
	clear(smmMuseumStore);
	file_to_map(smmMuseumStoreFile(), smmMuseumStore);
	smmMuseumStoreLoaded = true;
	smmMuseumStore[it.to_int()] = entry;
	map_to_file(smmMuseumStore, smmMuseumStoreFile());
	return true;
}

// Returns a validated ranking list. Optional lookups return an empty map on failure;
// an unavailable list must never be used to decide how many items to move or buy.
// The stored ranking is used whatever its age; the Museum is asked only for an
// item never seen before.
int [int, string] lookupCollection(item anItem, boolean required) {
	print("[" + anItem.to_int() + "]" + anItem + " @ " + historical_price(anItem)); // no mall search for a log line
	if (!smmMuseumStored(anItem))
		smmMuseumFetch(anItem);
	int [int, string] top10List = smmMuseumStoredList(anItem);

	if (!isValidTop10List(top10List)) {
		clear(top10List);
		string why = smmMuseumNobodyHas(anItem) ? "Nobody has " + anItem + " on display; there is no ranking list"
			: "Top 10 rankings unavailable for " + anItem;
		if (required)
			abort("lookupCollection: " + why);
		print(why + "; skipping ranking operations.", "orange");
		return top10List;
	}
	int age = smmMuseumAgeDays(anItem);
	if (age > 0)
		print("Museum ranking is " + age + " day" + (age == 1 ? "" : "s") + " old.");
	return top10List;
}

// Preserve the strict behavior expected by other scripts.
int [int, string] lookupCollection(item anItem) {
	return lookupCollection(anItem, true);
}


void printTop10Item(item anItem) {
	lookupCollection(anItem).printTop10List();
}



void printMonsterArray(boolean [monster] someMons) {
	if (count(someMons) > 0) {
		monster [int] sortableMons;
		int idx;
		foreach amon in someMons
			sortableMons[idx++] = amon;
		sort sortableMons by value.to_string();

		foreach i, amon in sortableMons {
			string textColour = element_color(amon.monster_element());
			if (amon.boss) textColour = "red";

			string copyableString;
			if (isCopyable(amon)) copyableString = " (copyable)";

			string ppOnlyItemString;
			if (hasPPOnly(amon)) ppOnlyItemString = " (pp-only item)";

			print("[" + amon.to_int() + "]" + amon + copyableString, textColour);
		}
	} else
		print("no monsters");
	print("total monsters: " + count(someMons));
}


monster [] monstersMatchingPhylum(phylum matchingPhylum, boolean doPrint) {
	cprint(doPrint, "monsters matching phylum " + matchingPhylum + ":", "green");

	boolean [monster] matchingRems;
	monster [int] rval;
	int idx;
	foreach amon in $monsters[] {
		if (amon.monster_phylum() == matchingPhylum) {
			matchingRems[amon] = true;
			rval[idx++] = amon;
		}
	}

	if (doPrint)
		printMonsterArray(matchingRems);
	return rval;
}

monster [] monstersMatchingPhylum(phylum matchingPhylum) {
	return monstersMatchingPhylum(matchingPhylum, true);
}



float itemBaseDropChance(item wantedItem, monster fromMonster) {
	foreach index, data in item_drops_array(fromMonster) {
		if (data.drop == wantedItem)
			return data.rate;
	}

	abort(fromMonster + " does not drop " + wantedItem);
	return 0;
}


float itemDropBonusNeededToGuarantee(item wantedItem, monster fromMonster) {
	return ((100.0 / itemBaseDropChance(wantedItem, fromMonster)) - 1) * 100.0;
}



// returns true if we're an accordion thief with an accordion equipped
boolean atAccordionEquipped() {
	return my_class() == $class[accordion thief] && item_type(equipped_item($slot[weapon])) == "accordion";
}



// returns the total number of adventures gained at rollover. Includes:
// base 40, gains from outfit, gains from special days, any special items that may affect adv at rollover
// if shouldSimulate is true, will use maximize to figure out a best case scenario for outfit, if false, will use whatever we're wearing now
int adventureGainAtRollover(boolean shouldSimulate) {
	int adv = 40;

	if (shouldSimulate) {
		maximize("adventures, switch tot", true);
		adv += numeric_modifier("Generated:_spec", "Adventures");
	} else {
		adv += numeric_modifier("Adventures");
	}

	int circadianRhythmsAdventures = "_circadianRhythmsAdventures".get_property().to_int();
	adv += circadianRhythmsAdventures;

	if (to_boolean(get_property("_borrowedTimeUsed"))) adv -= 20;
	adv += to_int(get_property("extraRolloverAdventures")); // not sure what this is, seems to be 0

	if (gameday_to_string() == "Carlvember 5") adv += 10;

	return adv;
}

int adventureGainAtRollover() {
	return adventureGainAtRollover(false);
}

int myAdventuresAtRollover(boolean shouldSimulate) {
	return adventureGainAtRollover() + my_adventures();
}

// total adventures at rollover based on what you have on now
int myAdventuresAtRollover() {
	return myAdventuresAtRollover(false);
}


void clearGoals() {
	/*int i;
	string g;
	foreach i,g in get_goals();
		remove_item_condition(i, to_item(g)); */
	// above doesn't work for some reason
	cli_execute("goal clear");
}

boolean haveGoals() {
	return count(get_goals()) > 0;
}


// -------------------------------------
// FINANCIAL UTILITIES ITEM UTILITIES MEAT UTILITIES ECONOMIC UTILTIES
// -------------------------------------


int gkDCSaveAmount = get_property("smm.dcSaveAmount") == "" ? 1 : get_property("smm.dcSaveAmount").to_int(); // amount to save from going into the display case

boolean [item] smmKeepOneItems(string flags) {
	boolean [string] names;
	boolean singleton;
	foreach i, line in split_string(flags,"\\r?\\n") {
		if (line.starts_with(" > ")) { singleton=line==" > singleton"; continue; }
		if (singleton && line!="") names[line.to_lower_case()]=true;
	}
	boolean [item] items;
	// Resolve known names without asking the server or emitting unknown-item
	// errors for a comment, old item name or future flag-file section.
	foreach it in $items[] if (it!=$item[none] && (names contains it.to_string().to_lower_case())) items[it]=true;
	return items;
}

boolean smmKeepOneLoaded;
boolean [item] smmKeepOneCache;
boolean smmKeepOne(item it) {
	if (!smmKeepOneLoaded) {
		smmKeepOneCache=smmKeepOneItems(to_string(file_to_buffer("itemflags.txt")));
		smmKeepOneLoaded=true;
	}
	return smmKeepOneCache contains it;
}

int smmSaveAmountWithKeepOne(int chosen, boolean keepOne) {
	return max(max(0,chosen),keepOne ? 1 : 0);
}

// returns the amount of the given item to save in inventory
// usually returns 1, but some items override that default
int saveAmount(item anItem) {
	boolean keepOne=smmKeepOne(anItem);
	// dc will call these functions (is_hatchling, is_gift, etc) on each item. if that function returns true for
	// the item, dc will save the associated number in this map instead of the default gkDCSaveAmount
	int [string] kTypeSaveMap = {
		"is_equipment" : 3, // any type of equipment
		"is_gift" : 3, // gifts
		"is_skillbook" : 0, // skillbooks
		"is_hatchling" : 0, // hatchlings
		"is_tattookit" : 0, // tattoo kits
	};

	// ITEM-SPECIFIC OVERRIDES
	int [item] kSaveAmountItemMap = {
		$item[Guzzlr tattoo kit] : 0,
	};
	foreach it, amt in kSaveAmountItemMap
		if (anItem == it)
			return smmSaveAmountWithKeepOne(amt,keepOne);

	// DEFAULT SAVE AMOUNT
	int saveAmount = gkDCSaveAmount;

	// CATEGORY-BASED OVERRIDES
	foreach evalString, tmpSaveAmount in kTypeSaveMap {
		boolean shouldSave = call boolean evalString (anItem);
		if (shouldSave) {
			saveAmount = tmpSaveAmount;
		}
	}

	return smmSaveAmountWithKeepOne(saveAmount,keepOne);
}



void printReceiptItem(item anItem, int amt, int price) {
	print(amt + "X " + anItem + " @ " + price, "green");
}

int receiptTotal(int [item] receipt, boolean printTotal) {
	int numItems, meat;
	foreach anItem in receipt {
		numItems += receipt[anItem];
		meat += cheapest_price(anItem) * receipt[anItem];
	}
	cprint(printTotal, "TOTAL of " + numItems + " items @ " + meat + " meat (estimated)", "green");
	return meat;
}

int printReceipt(int [item] receipt, boolean printTotal) {
	int numItems, meat;
	foreach anItem in receipt {
		int buyPrice = cheapest_price(anItem);
		printReceiptItem(anItem, receipt[anItem], buyPrice);
		numItems += receipt[anItem];
		meat += buyPrice * receipt[anItem];
	}
	cprint(printTotal, "TOTAL of " + count(receipt) + " unique items, " + numItems + " total items @ " + meat + " meat (estimated)", "green");
	return meat;
}

int printReceipt(int [item] receipt) {
	return printReceipt(receipt, true);
}



// returns the higher of the minPrice or the current market price
int undercutPriceWithMin(item itemToUndercut, int minPrice) {
	int itemPrice = realMallPrice(itemToUndercut);
	if (itemPrice < 0) {
		print("price is less than 0 for " + itemToUndercut + ", manual intervention required", "red");
		abort(); // ?????
		return minPrice;
	}

	int actualPrice = max(itemPrice, minPrice);
	return actualPrice;
}

// returns the price the item was set to or 0 if repricing was unsuccessful
int undercutWithMinPrice(item itemToUndercut, int limit, int minPrice) {
	int undercutPrice = undercutPriceWithMin(itemToUndercut, minPrice);
	if (reprice_shop(undercutPrice, limit, itemToUndercut))
		return undercutPrice;
	else
		return 0;
}


// The stored Museum ranking (any age); never makes a request.
int [int,string] smmMuseumCachedCollection(item it) {
    return smmMuseumStoredList(it);
}

// The Museum step sachamm/KoL's keep-or-sell test keeps for an item (KoL#599),
// written by its spending step to smm.IR.museumKeepTo.<item ID>: "ten" (copies
// past the top ten are for sale) or "none" (every copy is). "" for every other
// item, for any other value, and while the test (smm.IR.keepOrSell) is off:
// the guards below then follow their own rule.
string smmMuseumKeepToFrom(string enabled, string stored) {
    return enabled=="true" && (stored=="ten" || stored=="none") ? stored : "";
}
string smmMuseumKeepTo(item it) {
    return smmMuseumKeepToFrom(get_property("smm.IR.keepOrSell"),get_property("smm.IR.museumKeepTo."+it.to_int()));
}

// Copies that beat tenth place among the other collectors; 1 with fewer than ten.
int smmMuseumTenthTarget(int [int,string] ranks) {
    int [int] others;
    foreach rank, name, amount in ranks if (!isMe(name)) others[count(others)]=amount;
    sort others by value;
    return count(others)>=10 ? others[count(others)-10]+1 : 1;
}

// Copies the sale guard keeps back: the larger of the recorded hold and what the
// top ten still needs. Under the answer "ten" the hold, which may have been made
// for first place, does not count.
int smmMuseumSaleReserve(string keepTo, int inventory, int hold, int tenth, int displayed) {
    int needed=max(0,tenth-displayed);
    return keepTo=="ten" ? needed : max(needed,min(inventory,max(0,hold)));
}

// Do not sell copies already earmarked by the route, or the stock needed to
// reach the acceptable top-ten milestone. A specific liquidation override is
// explicit; no ranking request is hidden inside a store-heartbeat operation.
int smmMuseumSaleQuantity(item it, int requested) {
    if (requested<=0 || get_property("smm.IR.museum")=="false" || !is_displayable(it) || get_property("smm.IR.museumSell."+it.to_int())=="true"
        || smmMuseumKeepTo(it)=="none") return requested;
    int available=available_amount(it);
    int [int,string] ranks=smmMuseumCachedCollection(it);
    if (!isValidTop10List(ranks)) return 0;
    int protected=smmMuseumSaleReserve(smmMuseumKeepTo(it),item_amount(it),get_property("smm.IR.museumHold."+it.to_int()).to_int(),smmMuseumTenthTarget(ranks),display_amount(it));
    return min(requested,max(0,available-protected));
}

// ---------------------------------------------------------------- Museum: spending owned copies
// Until we are #1 in the Museum for an item, every copy we own is collection
// stock: eating, drinking, chewing, using, folding or crafting with it is a
// loss, not a free action. Copies beyond the #1 target (strongest other
// collection + smm.IR.museumBuffer / smm.dcOvershootAmount, default 11) are
// spare and may be spent. Without ranking data every owned copy is reserved.
// Opt out per item with smm.IR.museumSpend.<item ID>=true, or entirely with
// smm.IR.museum=false. The museumSafe* wrappers below behave like the built-ins
// but refuse to spend reserved copies; for tradeable items they first get
// fresh copies (retrieve_item, so mall buying follows KoLmafia's settings).

int smmMuseumOwnedCopies(item it) {
	return item_amount(it) + closet_amount(it) + storage_amount(it) + equipped_amount(it);
}

// Display Case count that makes us #1 with a buffer: strongest other collection
// + smm.IR.museumBuffer (else smm.dcOvershootAmount, else 11). -1 when there is
// no ranking; asks the Museum (one request) when
// allowLookup and the item has never been looked up.
int smmMuseumFirstMargin() {
	string margin = get_property("smm.IR.museumBuffer");
	if (margin == "") margin = get_property("smm.dcOvershootAmount");
	return margin == "" ? 11 : max(1, margin.to_int());
}

int smmMuseumFirstTarget(int [int,string] ranks) {
	if (!isValidTop10List(ranks)) return -1;
	int strongest = 0;
	foreach rank, name, amount in ranks if (!isMe(name)) strongest = max(strongest, amount);
	return max(1, strongest + smmMuseumFirstMargin());
}

int smmMuseumFirstTarget(item it, boolean allowLookup) {
	int [int,string] ranks = smmMuseumCachedCollection(it);
	if (!isValidTop10List(ranks) && allowLookup && !smmMuseumStored(it))
		ranks = lookupCollection(it, false);
	if (!isValidTop10List(ranks) && smmMuseumNobodyHas(it)) return smmMuseumFirstMargin();
	return smmMuseumFirstTarget(ranks);
}

// Untradeable items no recipe makes can never be replaced (Sacha, 2026-12-15):
// keep them, in the Display Case or in reserve, until we hold first place with
// 50% to spare, i.e. 1.5x the count that takes first place (strongest other
// collection + 1). Only copies above that may be used. Never lower than the
// usual #1 target, so the buffer for small collections stays.
boolean smmMuseumScarce(item it) {
	return it != $item[none] && !it.tradeable && count(get_ingredients(it)) == 0;
}

int smmMuseumScarceTarget(int firstTarget, int strongest) {
	if (firstTarget < 0) return firstTarget;
	return max(firstTarget, ceil(1.5 * (max(0, strongest) + 1)));
}

int smmMuseumStrongestOther(int [int,string] ranks) {
	int strongest = 0;
	foreach rank, name, amount in ranks if (!isMe(name)) strongest = max(strongest, amount);
	return strongest;
}

// Copies kept back from spending: the #1 target, raised for scarce items.
int smmMuseumKeepTarget(item it, boolean allowLookup) {
	int target = smmMuseumFirstTarget(it, allowLookup);
	if (target < 0 || !smmMuseumScarce(it)) return target;
	return smmMuseumScarceTarget(target, smmMuseumStrongestOther(smmMuseumCachedCollection(it)));
}

// Copies kept back under a keep-or-sell answer: none, or what the top ten needs
// (every owned copy without a ranking).
int smmMuseumKeepToReserve(string keepTo, int owned, boolean known, int tenth, int displayed) {
	if (keepTo == "none") return 0;
	return known ? max(0, min(owned, tenth - displayed)) : owned;
}

// Copies the Museum still needs for #1 (all owned copies when there is no ranking).
int smmMuseumReservedCopies(item it, boolean allowLookup) {
	if (it == $item[none] || get_property("smm.IR.museum") == "false" || !is_displayable(it)) return 0;
	if (get_property("smm.IR.museumSpend." + it.to_int()) == "true") return 0;
	int owned = smmMuseumOwnedCopies(it);
	if (owned <= 0) return 0;
	string keepTo = smmMuseumKeepTo(it);
	if (keepTo == "none") return 0;
	if (keepTo != "") {
		int [int,string] ranks = smmMuseumCachedCollection(it);
		boolean ranked = isValidTop10List(ranks);
		return smmMuseumKeepToReserve(keepTo, owned, ranked || smmMuseumNobodyHas(it), ranked ? smmMuseumTenthTarget(ranks) : 1, display_amount(it));
	}
	int target = smmMuseumKeepTarget(it, allowLookup);
	if (target < 0) return owned;
	return max(0, min(owned, target - display_amount(it)));
}

int smmMuseumReservedCopies(item it) {
	return smmMuseumReservedCopies(it, true);
}

// The recorded hold a combat macro may not spend. An item with a keep-or-sell
// answer has only that answer's reserve: its hold may have been for first place.
int smmMuseumMacroHold(string keepTo, int recorded) {
 return keepTo=="" ? max(0,recorded) : 0;
}

string smmMuseumGuardMacro(string macro) {
 if (get_property("smm.IR.museum")=="false") return macro;
 SmmMuseumMacroUse use=smmMuseumMacroUses(macro);
 int [item] physical; int [item] spare; boolean [item] reusable;
 foreach it, quantity in use.uses {
  physical[it]=item_amount(it); reusable[it]=smmMuseumMacroToolReusable(it);
  int reserve=smmMuseumReservedCopies(it,false); // never ask the Museum during combat
  spare[it]=max(0,min(physical[it],smmMuseumOwnedCopies(it)-reserve));
  spare[it]=min(spare[it],max(0,physical[it]-smmMuseumMacroHold(smmMuseumKeepTo(it),get_property("smm.IR.museumHold."+it.to_int()).to_int())));
 }
 return smmMuseumMacroReady(use,physical,spare,reusable) ? macro
  : "abort Museum: combat macro needs unreserved owned items and bounded uses;";
}

// Native retrieval targets inventory. Only the deficit in total owned stock
// needs replacing. The adapter explicitly moves closet/storage stock first.
int smmMuseumRetrievalTarget(int quantity, int reserved, int owned, int inventory, boolean adapted) {
	if (adapted) return quantity + reserved;
	return inventory + max(0, quantity - (owned - reserved));
}

record SmmMuseumStock {
	int owned; // Inventory plus closet, storage and equipped copies.
	int inventory;
};

string smmMuseumRetrievalFixture;

boolean smmMuseumEnsureSpare(item it, int quantity, int reserved, SmmMuseumStock stock) {
	if (stock.inventory < 0 || stock.owned < stock.inventory) return false;
	if (stock.owned - reserved >= quantity) return true;
	if (!it.tradeable) return false;

	boolean adapted = smmAcquisitionBuyAdapter != "";
	// Bulk-transfer only sources enabled for native retrieval. Count actual
	// inventory afterwards so a failed transfer cannot inflate a purchase.
	if (!adapted) {
		if (smmMuseumRetrievalFixture != "") {
			if (!(call boolean smmMuseumRetrievalFixture(0, stock))) return false;
		} else {
			int closet = closet_amount(it);
			int storage = storage_amount(it);
			if (closet > 0 && get_property("autoSatisfyWithCloset").to_boolean()
				&& !take_closet(closet, it)) return false;
			if (storage > 0 && can_interact() && get_property("autoSatisfyWithStorage").to_boolean()
				&& !take_storage(storage, it)) return false;
			stock.inventory = item_amount(it);
			stock.owned = smmMuseumOwnedCopies(it);
		}
	}
	int target = smmMuseumRetrievalTarget(quantity, reserved, stock.owned, stock.inventory, adapted);
	if (smmMuseumRetrievalFixture == "") {
		smmAcquisitionRetrieve(target, it);
		stock.owned = smmMuseumOwnedCopies(it);
	} else {
		boolean retrieved = call boolean smmMuseumRetrievalFixture(target, stock);
	}
	return stock.owned - reserved >= quantity;
}

// True when quantity copies can be spent without touching the Museum reserve.
// For tradeable items, first gets enough fresh copies to leave the reserve intact.
boolean smmMuseumMaySpend(item it, int quantity) {
	if (quantity <= 0) return true;
	int reserved = smmMuseumReservedCopies(it);
	if (reserved <= 0) return true;
	SmmMuseumStock stock = new SmmMuseumStock(smmMuseumOwnedCopies(it), item_amount(it));
	if (smmMuseumEnsureSpare(it, quantity, reserved, stock)) return true;
	print("Museum: keeping " + reserved + " " + it + " for the Display Case (#1 target; first place plus 50% for an untradeable, uncraftable item), so not spending " + quantity
		+ ". Set smm.IR.museumSpend." + it.to_int() + "=true to allow it.", "orange");
	return false;
}

// Crafting spends every ingredient.
boolean smmMuseumMaySpendIngredients(item product, int quantity) {
	foreach ingredient, amount in get_ingredients(product)
		if (!smmMuseumMaySpend(ingredient, amount * quantity)) return false;
	return true;
}

// Organ space another owner holds in the shared resource planner
// (resources reserve organ.liver quest 2) is not filled here. The current
// owner is smmPlanner.owner, "legacy" when unset; its own holds do not count.
boolean smmOrganFits(int free, int reservedForOthers, int need) {
	return need <= 0 || need <= free - max(0, reservedForOthers);
}

boolean smmOrganMaySpend(string pool, int free, int need) {
	string owner = get_property("smmPlanner.owner");
	if (owner == "") owner = "legacy";
	int held = smmRPReservedForOthers(pool, owner, smmRPReservations());
	if (smmOrganFits(free, held, need)) return true;
	print("Not consuming: " + need + " " + pool + " wanted, " + free + " free, " + held + " reserved for other work (resources status).", "orange");
	return false;
}

// Cooperative callers acquire finished inventory through their policy before
// entering native consumption, which otherwise retrieves missing items itself.
boolean smmConsumptionReady(int quantity,item it,boolean spent) {
 if (quantity<1 || it==$item[none] || !smmRPMayConsume(quantity,it)) return false;
 if (spent && !smmMuseumMaySpend(it,quantity)) return false;
 if (smmAcquisitionBuyAdapter!="" && !smmAcquisitionRetrieve(spent ? quantity : 1,it)) return false;
 return smmRPMayConsume(quantity,it);
}
boolean museumSafeEat(int quantity, item it) { return smmConsumptionReady(quantity,it,true) && eat(quantity, it); }
boolean museumSafeDrink(int quantity, item it) { return smmConsumptionReady(quantity,it,true) && drink(quantity, it); }
boolean museumSafeOverdrink(int quantity, item it) { return smmConsumptionReady(quantity,it,true) && overdrink(quantity, it); }
boolean museumSafeChew(int quantity, item it) { return smmConsumptionReady(quantity,it,true) && chew(quantity, it); }
boolean museumSafeUse(int quantity, item it) { return smmConsumptionReady(quantity,it,!smmItemKeptOnUse(it)) && use(quantity, it); }
boolean museumSafeUse(item it) { return museumSafeUse(1,it); }
boolean museumSafeUse(item it,int quantity) { return museumSafeUse(quantity,it); }

// Restores MP from owned sources only, with or without a purchase adapter: an
// unscoped restore_mp() can buy NPC-store restorers.
boolean smmRestoreMP(int target) {
 if (target<0 || smmRecoveryRunning) return false;
 SmmRecoveryState before=smmRecoveryState();
 if (!before.active) return target==0;
 target=smmRecoveryConfiguredTarget(before.mp,before.maxmp,target,smmRecoveryProperty("mpAutoRecovery").to_float(),smmRecoveryProperty("mpAutoRecoveryTarget").to_float());
 if (target<0) return false;
 if (before.mp>=target) return true;
 if (!before.active || (!smmRecoveryPolicyTestMode && (current_round()>0 || handling_choice()))) return false;
 string [string] saved;
 foreach pref in $strings[autoSatisfyWithMall,autoSatisfyWithNPCs,autoSatisfyWithCoinmasters,autoSatisfyWithCloset,autoSatisfyWithStorage,autoSatisfyWithStash,autoSatisfyWithShop,autoRepairBoxServants,autoBuyPriceLimit,buyScript,recoveryScript,mpAutoRecoveryItems]
  saved[pref]=smmRecoveryProperty(pref);
 string permitted;
 foreach i, entry in saved["mpAutoRecoveryItems"].split_string(";") {
  string trimmed=smmRecoveryTrim(entry);
  if (trimmed.to_lower_case()=="visit the nuns") {
   int nunsUsed=smmRecoveryNunsVisitsUsed(smmRecoveryProperty("nunsVisits"));
   int nunsRemaining=nunsUsed<0 ? 0 : max(0,3-nunsUsed);
   int [string] nunsCost;
   nunsCost["mp.nuns"]=1;
   if (smmOwnedRecoveryNunsReady(trimmed,smmRecoveryProperty("sidequestNunsCompleted"),nunsUsed,smmRPAllowedUses(nunsRemaining,nunsCost)))
    permitted+=(permitted=="" ? "" : ";")+trimmed;
   continue;
  }
  item it=to_item(entry);
  if (it==$item[none]) continue;
  int physical=item_amount(it);
  if (smmOwnedRecoveryItemReady(it,physical,smmMuseumOwnedCopies(it),smmMuseumReservedCopies(it,false),smmRPAllowedUses(physical,smmRPItemCosts(it))))
   permitted+=(permitted=="" ? "" : ";")+entry;
 }
 int cash=before.meat; int turns=before.turns; int adventures=before.adventures;
 string epoch=smmRPEpoch();
 smmRecoveryRunning=true;
 try {
  foreach pref, value in saved smmRecoverySetProperty(pref,pref=="autoBuyPriceLimit" ? "-1" : pref=="buyScript" ? "" : pref=="recoveryScript" ? (smmRecoveryScriptOwnedSafe(value) ? value : "") : pref=="mpAutoRecoveryItems" ? permitted : "false");
  boolean ok;
  if (smmRecoveryPolicyTestMode) {
   if (smmRecoveryTestAction=="") abort("Recovery fixture callback is required");
   ok=call boolean smmRecoveryTestAction(target);
  } else ok=restore_mp(target);
  SmmRecoveryState after=smmRecoveryState();
  return ok && after.mp>=target && after.meat==cash && after.turns==turns && after.adventures==adventures && smmRPEpoch()==epoch;
 } finally {
  foreach pref, value in saved smmRecoverySetProperty(pref,value);
  smmRecoveryRunning=false;
 }
}

// Kept for existing callers: every restore is owned-only now.
boolean smmRestoreMP(int target,boolean ownedOnly) { return smmRestoreMP(target); }
boolean smmRestoreOwnedMP(int target) { return smmRestoreMP(target); }
// Prepare an owned-input chain from the leaves upward. Never let native
// retrieval choose a hidden recipe or spend a protected intermediate for us.
boolean smmMuseumCreateOwned(int quantity,item product,string ancestors,int depth) {
 if (quantity<=0 || product==$item[none] || depth>20 || ancestors.contains_text("|"+product.to_int()+"|")) return false;
 if (!smmAcquisitionMayCreate(quantity,product)) return false;
 int [item] ingredients=get_ingredients(product);
 if (count(ingredients)==0) return false;
 ancestors+="|"+product.to_int()+"|";
 foreach ingredient, amount in ingredients {
  if (amount<=0 || quantity>2000000000/amount) return false;
  int needed=amount*quantity;
  int spare=max(0,min(item_amount(ingredient),smmMuseumOwnedCopies(ingredient)-smmMuseumReservedCopies(ingredient)));
  if (spare<needed && !smmMuseumCreateOwned(needed-spare,ingredient,ancestors,depth+1)) return false;
 }
 // Different branches may share leaves. Recheck the full batch after all
 // preparation; new intermediate copies can themselves be Museum stock.
 foreach ingredient, amount in ingredients
  if (item_amount(ingredient)<amount*quantity || smmMuseumOwnedCopies(ingredient)-smmMuseumReservedCopies(ingredient)<amount*quantity) return false;
 return smmAcquisitionMayCreate(quantity,product) && create(quantity,product);
}

boolean smmMuseumCraftTestMode;
string [string] smmMuseumCraftTestProperties;
string smmMuseumCraftProperty(string pref) { return smmMuseumCraftTestMode ? smmMuseumCraftTestProperties[pref] : get_property(pref); }
void smmMuseumCraftSetProperty(string pref,string value) {
 if (smmMuseumCraftTestMode) smmMuseumCraftTestProperties[pref]=value;
 else set_property(pref,value);
}
boolean museumSafeCreate(int quantity, item it) {
 if (quantity<=0 || it==$item[none]) return false;
 string [string] saved;
 foreach pref in $strings[autoSatisfyWithMall,autoSatisfyWithNPCs,autoSatisfyWithCoinmasters,autoSatisfyWithCloset,autoSatisfyWithStorage,autoSatisfyWithStash,autoSatisfyWithShop,autoRepairBoxServants,buyScript]
  saved[pref]=smmMuseumCraftProperty(pref);
 boolean created;
 try {
  foreach pref, value in saved smmMuseumCraftSetProperty(pref,pref=="buyScript" ? "" : "false");
  created=smmMuseumCreateOwned(quantity,it,"",0);
 } finally { foreach pref, value in saved smmMuseumCraftSetProperty(pref,value); }
 if (!created) print("Museum: could not create "+quantity+" "+it+" from unreserved owned inputs; no automatic acquisition was allowed.","orange");
 return created;
}
// Folding turns a copy of one form into another and KoLmafia picks the source
// form, so only fold when every other form we own has a spare copy.
boolean smmMuseumFoldSourcesSpare(item into) {
	foreach form in get_related(into, "fold")
		if (form != into && item_amount(form) > 0 && smmMuseumOwnedCopies(form) - smmMuseumReservedCopies(form) <= 0) {
			print("Museum: not folding into " + into + ": the " + form + " copies are kept for the Display Case.", "orange");
			return false;
		}
	return true;
}



// stockAmount is the target stock amount, a zero stockAmount means stock all of theItem
// saveAmount is the amount of items in all inventory locations (including the display case) to save
boolean stockItem(int minPrice, int limit, int stockAmount, int saveAmount, item theItem) {
	int lowestPrice = realMallPrice(theItem);
	int price = max(minPrice, lowestPrice - 11);

	int stockedAmount = shop_amount(theItem);
	int availableAmount = available_amount(theItem) + stockedAmount;
	int targetStockAmount = max(min(stockAmount, availableAmount - saveAmount), 0);
	int delta = targetStockAmount - stockedAmount;
	if (delta > 0 && delta > availableAmount - saveAmount) {
		print("don't have enough " + theItem + " to stock " + delta + " more -- inventory amount: " + item_amount(theItem) + ", save amount: " + saveAmount, "red");
		return false;
	}

	print("stocking " + theItem + "@" + price + "(min price: " + minPrice + ") limit: " + limit
		+ ", target amt: " + stockAmount + ", save amt: " + saveAmount + ", actual target stock amt: " + targetStockAmount
		+ " -- lowest mkt price: " + lowestPrice + ", stocked amt: " + stockedAmount
		+ ", avail amt: " + availableAmount + ", delta: " + delta, "green");

	if (stockedAmount > 0 && price != shop_price(theItem) || limit != shop_limit(theItem)) {
		reprice_shop(price, limit, theItem);
	}

    if (delta>0) delta=smmMuseumSaleQuantity(theItem,delta);

	if (delta < 0) {
		print("removing " + (-delta) + " of " + theItem + "@" + price, "blue");
		return take_shop(-delta, theItem);
	}

	if (delta > 0) {
		print("adding " + delta + " of " + theItem + "@" + price, "blue");
		if (!smmAcquisitionRetrieve(delta, theItem))
			abort("could not retrieve " + delta + " of " + theItem + " for store stocking");
		return put_shop(price, limit, delta, theItem);
	}

	return true; // delta == 0
}


// stockAmount is the target stock amount, a zero stockAmount means stock all of theItem
// a negative stockAmount means stock all of theItem except abs(stockAmount)
boolean stockItem(int minPrice, int limit, int stockAmount, item theItem) {
	int lowestPrice = realMallPrice(theItem);
	int price = max(minPrice, lowestPrice - 11);

	int stockedAmount = shop_amount(theItem);
	int delta = stockAmount - stockedAmount;
	if (stockAmount < 0) {
		delta = available_amount(theItem) + stockAmount;
	}
	if (delta > available_amount(theItem)) {
		print("don't have enough " + theItem + " to stock " + delta + " more -- inventory amount: " + item_amount(theItem), "red");
		return false;
	}

	print("stocking " + theItem + "@" + price + "(min price given: " + minPrice + ") limit " + limit + ", target amount: " + stockAmount + " -- lowest price on market: " + lowestPrice + ", stocked amount: " + stockedAmount + ", delta: " + delta, "green");

	if (price != shop_price(theItem) || limit != shop_limit(theItem)) {
		reprice_shop(price, limit, theItem);
	}

    if (delta>0) delta=smmMuseumSaleQuantity(theItem,delta);

	if (delta < 0) {
		print("removing " + (-delta) + " of " + theItem + "@" + price, "blue");
		return take_shop(-delta, theItem);
	}

	if (delta > 0) {
		print("adding " + delta + " of " + theItem + "@" + price, "blue");
		if (!smmAcquisitionRetrieve(delta, theItem))
			abort("could not retrieve " + delta + " of " + theItem + " for store stocking");
		return put_shop(price, limit, delta, theItem);
	}

	return true; // delta == 0
}

// uses stockItem to stock the item with a price set by the higher of the current market price or the given minPrice
boolean undercutItemWithMin(int minPrice, int limit, int stockAmount, item theItem) {
	return stockItem(undercutPriceWithMin(theItem, minPrice), limit, stockAmount, theItem);
}

boolean stockItem(int limit, int stockAmount, item theItem) {
	return stockItem(current_price(theItem) - 11, limit, stockAmount, theItem);
}


boolean stockAllItem(item theItem, int minPrice, int limit) {
	return stockItem(minPrice, limit, available_amount(theItem) + shop_amount(theItem), theItem);
}


// stock item with min price equal to cost of a clover plus the turn cost
boolean stockLuckyItem(item theItem, int stockAmount, int limit, int saveAmount) {
	int cloverCost = current_price(theItem);
	return stockItem(cloverCost + kTurnValue, limit, stockAmount, saveAmount, theItem);
}

boolean stockLuckyItem(item theItem, int stockAmount, int limit) {
	int cloverCost = current_price(theItem);
	return stockItem(cloverCost + kTurnValue, limit, stockAmount, theItem);
}



// given an array of amounts indexed by items and prices, will attempt to purchase the amount of each item at the specified price.
void buySpecials(int [item, int] buyMap) {
	int startingMeat = my_meat();
	int [item] receipt;

	boolean batched=smmAcquisitionBuyAdapter=="";
	if (batched) batch_open();
	foreach buyItem, price, amount in buyMap {
		int itemsBought;
		print("buying " + amount + "x " + buyItem + "@" + price);
		if (!inRonin())
			itemsBought = smmAcquisitionBuy(amount, buyItem, price);
		else if (batched)
			itemsBought = buy_using_storage(amount, buyItem, price);

		if (itemsBought > 0)
			receipt[buyItem] = itemsBought;
	}
	boolean success = !batched || batch_close();
	if (!success) abort("buy batch wasn't successful!");

	print("buySpecials receipt:");
	printReceipt(receipt);
	print("actual meat spent: " + (startingMeat - my_meat()), "blue");
}



// ensures we have the mats to craft craftable, buying them if we don't have them
boolean ensure_have_mats(item craftable, int needed) {
	assert(isCraftable(craftable), "ensure_have_mats: " + craftable + " is not craftable");

	foreach mat, amt in get_ingredients(craftable) {
		int avail = available_amount(mat);
		int matPrice = current_historical_price(mat);
		int required = amt * needed; // each craft takes amt of this ingredient
		if (avail < required) {
			if (matPrice > 0) {
				print("buying mat: " + mat + " @ " + matPrice, "red");
				// fullAcquire takes the total wanted on hand and returns how many of that total we now hold
				if (fullAcquire(mat, required) < required)
					return false;
			} else
				return false;
		}
	}

	return true;
}

boolean ensure_have_mats(item craftable) {
	return ensure_have_mats(craftable, 1);
}



// returns the possible profit from buying materials and selling the result (or vice versa with untinker??? unimplemented)
// profit is based on the crafting cost and EITHER the current market value, OR the current price in our shop, whichever is lower
// returns 0 if any mat is both unbuyable and uncraftable
int arbitrage(item arbIt, boolean shouldPrint) {
	assert(isCraftable(arbIt), "arbitrage: " + arbIt + " is not craftable");
	int buyPrice = current_price(arbIt);
	int myPrice = shop_price(arbIt);
	int sellPrice = myPrice > 0 ? min(buyPrice, myPrice) : buyPrice;
	int acquireCost = acquireCost(arbIt, shouldPrint);

	int [item] ingredients = get_ingredients(arbIt);
	int amtMeatPaste = count(ingredients) - 1;

	if (acquireCost == 0) {
		cprint(shouldPrint, "crafting " + arbIt + ": at least one ingredient cannot be bought or crafted from bought materials.");
		return 0;
	}

	int profit = sellPrice - acquireCost;
	cprint(shouldPrint, "TOTAL of " + count(ingredients) + " ingredients @ " + acquireCost + " meat (estimated)");
	cprint(shouldPrint, "potential profit on " + arbIt + ": " + profit);
	return profit;
}


int arbitrage(item arbIt) {
	return arbitrage(arbIt, true);
}


// recursive arbitrage, returns the profit on the top-level item ONLY
int arrbitrage(item arbIt, boolean shouldPrint) {
	int [item] ingredients = get_ingredients(arbIt);
	if (count(ingredients) > 0) {
		foreach it, amt in ingredients
			if (count(get_ingredients(it)) > 0) {
				arrbitrage(it, shouldPrint);
			}
	}

	cprint(shouldPrint, "");
	int profit = arbitrage(arbIt, shouldPrint);
	return profit;
}

int arrbitrage(item arbIt) {
	return arrbitrage(arbIt, true);
}



// tries to make a profit by buying the ingredients, crafting arbIt, and putting on the market
void doArbitrage(item arbIt, int stockTarget) {
	assert(stockTarget >= 0, "doArbitrage: invalid stockTarget");
	assert(arbIt != $item[none], "doArbitrage: invalid item");

	if (historical_age(arbIt) < gkStoreHeartbeat) {
		print("too soon to reconsider " + arbIt, "green");
		return;
	}

	float kSlop = 1.05;
	float kMinProfitPercent = 0.25;

	int mallPrice = realMallPrice(arbIt);
	int historicalCraftingCost = get_property("smm.ArbitrageCraftingCostFor" + arbIt).to_int();
	int minPrice = max(mallPrice, historicalCraftingCost * (1 + kMinProfitPercent));
	int kMinProfitThreshold = max(minPrice * kMinProfitPercent, 1000);

	int amountToCraft = max(stockTarget - shop_amount(arbIt), 0);
	int profit = arbitrage(arbIt, false);

	int [item] ingredients = get_ingredients(arbIt);
	if (!isCraftable(arbIt)) {
		print("we can't craft " + arbIt + ", no arbitrage opportunities", "orange");
		return;
	}

	print(arbIt + " stock target: " + stockTarget + " current stock: " + shop_amount(arbIt) + " delta: " + amountToCraft + ", expected profit per item: " + profit, "green");

	// SANITY CHECKS
	if (amountToCraft <= 0) {
		print("store is already stocked with " + stockTarget + "X " + arbIt, "blue");
		stockItem(minPrice - 1, 0, stockTarget, 0, arbIt); // undercut price
		return;
	}
	if (profit < kMinProfitThreshold) {
		print("not enough profit to be made on creating " + arbIt, "blue");
		stockItem(minPrice - 1, 0, shop_amount(arbIt), 0, arbIt); // undercut price
		return;
	}
	if (total_meat() < mallPrice * amountToCraft * 30) { // should have a fair cushion of meat before trying to arbitrage
	   print("not enough meat to safely arbitrage " + arbIt, "blue");
	   stockItem(minPrice - 1, 0, shop_amount(arbIt), 0, arbIt); // undercut price
	   return;
	}

	// ACQUIRE
	int acquireCost = acquireCost(arbIt, false);
	int acquired = newAcquire(arbIt, amountToCraft, acquireCost * kSlop);
	if (acquired == 0) {
	   print("was unable to newly acquire " + arbIt + " @ " + acquireCost + " (with a 5% slop)", "blue");
	   stockItem(minPrice - 1, 0, shop_amount(arbIt), 0, arbIt); // undercut price
	   return;
	}
	if (acquireCost > historicalCraftingCost) // it can only ever go UP so we can use it as a backstop for pricing
		set_property("smm.ArbitrageCraftingCostFor" + arbIt, acquireCost);

	// STOCK
	stockTarget -= (amountToCraft - acquired);
	stockItem(minPrice - 11, 0, stockTarget, 0, arbIt);
}


void doArrbitrage(item arbIt, int stockTarget) {
	doArbitrage(arbIt, stockTarget);
	print("");

	foreach it, amt in get_ingredients(arbIt) {
		if (count(get_ingredients(it)) > 0) {
			doArrbitrage(it, stockTarget);
		}
	}
}



// returns creatable items mapped to number of turns to craft
// creatable means we have the mats available or can buy them
// haveMatsOnly true iff we should return only those items we can create that we have mats for
int [item] creatableItems(boolean haveMatsOnly, boolean doPrint) {
	int [item] rval;
	int i;
	foreach it in $items[] {
		if (count(get_ingredients(it)) > 0 && (!haveMatsOnly || craftable_amount(it, true) > 0)) {
			i++;
			rval[it] = creatable_turns(it, 1, false);
			cprint(doPrint, it + " craftable with " + rval[it] + " turns, profit from crafting: " + historicalArbitrageProfit(it));
		}
	}

	cprint(doPrint, "total creatable items: " + i);

	return rval;
}

int [item] creatableItems(boolean haveMatsOnly) {
	return creatableItems(haveMatsOnly, true);
}


// returns items mapped to profit from crafting that item
// if onlyTurnCostingCrafts is true, only returns those craftables that have a turn cost
int [item] craftingEconomics(boolean onlyTurnCostingCrafts, boolean haveMatsOnly, boolean doPrint) {
	int [item] data = creatableItems(haveMatsOnly, false);
	item [int] sortableData;
	int i;
	int [item] resultData;

	foreach it, craftingTurns in data
		sortableData[i++] = it;

	sort sortableData by historicalArbitrageProfit(value);

	foreach idx, it in sortableData {
		if (!onlyTurnCostingCrafts || data[it] > 0) {
			int profit = historicalArbitrageProfit(it);
			cprint(profit > 0 && doPrint, it + " craftable with " + data[it] + " turns, profit from crafting: " + profit);
			resultData[it] = profit;
		}
	}

	return resultData;
}

int [item] craftingEconomics(boolean onlyTurnCostingCrafts, boolean haveMatsOnly) {
	return craftingEconomics(onlyTurnCostingCrafts, haveMatsOnly, true);
}



// Nominal recovery before the MP cap or wasted regeneration between fights.
float itemMPGained(item anItem) {
	float recovered=max(0,(anItem.minmp+anItem.maxmp)/2.0);
	effect anEffect = effect_modifier(anItem, "Effect");
	if (anEffect != $effect[none]) {
		float mpPerTurn=max(0,(numeric_modifier(anEffect,"MP Regen Min")+numeric_modifier(anEffect,"MP Regen Max"))/2.0);
		recovered+=mpPerTurn*max(0,numeric_modifier(anItem,"Effect Duration"));
	}
	return recovered;
}

// Preserve 0 for non-restoratives; an unknown price is not a free source.
float costPerMPGained(item anItem, int price) {
	float recovered=itemMPGained(anItem);
	if (recovered<=0) return 0;
	return price>0 ? price/recovered : kMaxInt;
}

float costPerMPGained(item anItem) {
	if (itemMPGained(anItem)<=0) return 0;
	return costPerMPGained(anItem,cheapest_price(anItem));
}

void printItemRange(int start, int end) {
	for i from start to end {
		item it = i.to_item();
		string questString = it.quest ? " (quest)" : "";
		print("[" + i + "]" + it + questString);
	}
}



// returns the cost of the given item per buff given, including the number used and the opportunity cost of using it
int costPerBuffPercentage(item itemToAnalyze, int buffPercentage, int useAmount, int opportunityCost) {
	return ((historical_price(itemToAnalyze) * useAmount) + opportunityCost) / buffPercentage;
}


// returns the cost of the given item per buffAmount given, including the number used and the opportunity cost of using it
int costPerBuffPerTurn(item itemToAnalyze, int buffAmount, int duration, int opportunityCost) {
	return round((historical_price(itemToAnalyze).to_float() + opportunityCost) / buffAmount / duration);
}


// returns the cost of the given item per buff turn, including the number used and the opportunity cost of using it
int costPerBuffTurn(item itemToAnalyze, int buffLength, int buffTurnsNeeded, int opportunityCost) {
	int useAmount = ceil(buffTurnsNeeded / buffLength);
	return ((historical_price(itemToAnalyze) * useAmount) + opportunityCost) / buffLength;
}



float estimateDropRate(item anItem) {
	float estimate = 5.0;
	// Silent by default; set smm.debugDropRates=true to see each fallback estimate.
	if (get_property("smm.debugDropRates") == "true") print("estimating " + estimate + "% drop rate for " + anItem, "orange");
	return 0.05;
}



// returns the meat value of all items (items only NOT MEAT) dropped by the given mob at the given item drop bonus
// if something is not salable at the mall (determined by the mall price being equal to the min price) use the autosell price in the calculation instead
int monsterItemMeatValue(monster mob, boolean conditionalDrops, float bonusItemDrop) {
	if (mob == $monster[none]) return 0;
	float bonusPP = 1.0 + numeric_modifier("Pickpocket Chance").to_float() / 100.0;
	float bonusItem = (1.0 + (bonusItemDrop/100.0));

	float totalMeatValue = 0;
	foreach index, data in item_drops_array(mob) {
		if (data.type == "p") continue; // pickpocket-only loot is not a normal combat drop
		if (data.type == "c" && !conditionalDrops) continue;

		float dropRate = min(1.0, (data.rate * bonusItem) / 100.0);
		if (data.type == "p") dropRate = min(1.0, (data.rate * bonusPP) / 100.0);
		if (data.type == "0") dropRate = (estimateDropRate(data.drop) * bonusItem); // no info available
		if (data.type == "f") dropRate = min(1.0, data.rate / 100.0); // fixed drop rate

		// ****SPECIAL CASE**** for gnasty/gnarly gnome
		if (mob == $monster[gnarly gnome] || mob == $monster[gnasty gnome])
			dropRate = dropRate / 3.0;

		int mallPrice = historical_price(data.drop);
		if (autosell_price(data.drop) > 0 && mallPrice == autosell_price(data.drop) * 2) { // unsellable item, use the autosell price iff it has a non-zero autosell price
			//print("unsellable item: " + data.drop);
			mallPrice = autosell_price(data.drop);
		}

// 		print(dropRate + " " + data.drop + " @ " + mallPrice); // debugging

		totalMeatValue += mallPrice * dropRate;
	}
	return totalMeatValue;
}

int monsterBaseItemMeatValue(monster mob, boolean conditionalDrops) {
	return monsterItemMeatValue(mob, conditionalDrops, 0);
}

int monsterCurrentItemMeatValue(monster mob, boolean conditionalDrops) {
	return monsterItemMeatValue(mob, conditionalDrops, item_drop_modifier());
}


// returns the meat value dropped by the given mob at the given item and meat drop level
int monsterMeatDropValue(monster mob, float bonusMeatDrop) {
	if (mob == $monster[none]) return 0;
	return meat_drop(mob) * (1 + bonusMeatDrop/100);
}

int monsterBaseMeatDropValue(monster mob) {
	return monsterMeatDropValue(mob, 0.0);
}

int monsterCurrentMeatDropValue(monster mob) {
	return monsterMeatDropValue(mob, meat_drop_modifier());
}



string dropTypeToString(string aTypeChar) {
	switch (aTypeChar) {
		case "": return "normal";
		case "0": return "no info available";
		case "n": return "not pp-able";
		case "c": return "conditional";
		case "p": return "pp-only";
		case "b": return "bounty";
		case "a": return "accordion";
		case "f": return "fixed"; // +item has no effect
	}
	print("unknown drop type: " + aTypeChar);
	return "";
}


float pp_chance(monster mob) {
	float discount = 1.0; // each subsequent pp-able item is less likely due to the fact that we stop after successfully pp'ing
	foreach idx, idr in ppItemDropsArray(mob) {
		if (idr.type != "n" && idr.type != "b") {
			float ppPercent = idr.rate * ((numeric_modifier("Pickpocket Chance") / 100.0) + 1.0) * discount;
			if (idr.type == "f") ppPercent = idr.rate * discount;
			int meatValue = historical_price(idr.drop) * (ppPercent / 100) * discount;
			discount = discount * (1 - (ppPercent / 100.0));
		}
	}

	return 1.0 - discount;
}



// calculates the value of pickpocketing the given monster at the given bonus pickpocket drop
// includes the discount for each subsequent pickpocketable item
int monsterPPMeatValue(monster mob, float bonusPPDrop, boolean doPrint) {
	float rval;
	cprint(doPrint, mob + " pp-able items with pp bonus: " + bonusPPDrop + "%", "blue");

	float discount = 1.0;
	foreach idx, idr in ppItemDropsArray(mob) {
		if (idr.type != "n" && idr.type != "b" && idr.type != "a") {
			float ppPercent = idr.rate * ((bonusPPDrop / 100.0) + 1.0) * discount;
			if (idr.type == "f") ppPercent = idr.rate * discount; // fixed drop rate

			float meatValue = historical_price(idr.drop) * (ppPercent / 100.0);
			rval += meatValue;

			string ppType = dropTypeToString(idr.type);
			cprint(doPrint, idr.drop + ": " + idr.rate + "% drop, discounted pp chance: " + ppPercent + "% - " + ppType + " @ " + historical_price(idr.drop) + ", discount: " + discount + ", value: " + meatValue, idr.type == "p" ? "green" : "");

			discount = discount * (1.0 - (ppPercent / 100.0));
		}
	}

	return rval;
}

int monsterPPMeatValue(monster mob, float bonusPPDrop) {
	return monsterPPMeatValue(mob, bonusPPDrop, true);
}

int monsterPPMeatValue(monster mob) {
	return monsterPPMeatValue(mob, numeric_modifier("Pickpocket Chance"), true);
}



float hugpocketChance(monster mob) {
	return 1.0 - (1.0 - pp_chance(mob)) ** 50.0;
}


// calculates the value of hugpocketing the given monster
int monsterHugpocketMeatValue(monster mob, boolean doPrint) {
	float rval;
	cprint(doPrint, mob + " hugpocket-able items", "blue");

	float discount = 1.0;
	float totalPPables = 0.0;
	float ppPercent;

	// normalize probabilities, first get the sum of all PP probabilities
	float ppAccumulator = 0.0;
	foreach idx, idr in ppItemDropsArray(mob) {
		if (idr.type != "n" && idr.type != "b" && idr.type != "a") {
			ppPercent = idr.rate * discount;
			ppAccumulator += ppPercent;
			discount = discount * (1.0 - (ppPercent / 100.0));
			print("ppPercent: " + ppPercent + ", ppAccumulator: " + ppAccumulator + ", discount: " + discount);
		}
	}

	discount = 1.0;
	foreach idx, idr in ppItemDropsArray(mob) {
		if (idr.type != "n" && idr.type != "b") {
			ppPercent = (idr.rate * discount) / ppAccumulator; // normalized percent chance of dropping (all ppPercent should sum to 100%)
			float meatValue = historical_price(idr.drop) * (ppPercent / 100.0);
			rval += meatValue;

			string ppType = dropTypeToString(idr.type);
			cprint(doPrint, idr.drop + ": " + idr.rate + "% drop, discounted pp chance: " + ppPercent + "% - " + ppType + " @ " + historical_price(idr.drop) + ", discount: " + discount + ", value: " + meatValue, idr.type == "p" ? "green" : "");

			discount = discount * (1.0 - (ppPercent / 100.0));
		}
	}

	float ppRange = 1.0 - ((1.0 - (ppAccumulator / 100.0)) ** 50); // chance that the hugpocket will return anything
	return rval * ppRange;
}

int monsterHugpocketMeatValue(monster mob) {
	return monsterHugpocketMeatValue(mob, true);
}



void locationPPDetails(location aloc) {
	foreach mob, rate in appearance_rates(aloc)
		if (mob != $monster[none]) {
			print("monster: " + mob + " appearing " + rate, "blue");
			monsterPPMeatValue(mob);
		}
}



// Mafia's MonsterData.doneWithItems integrates over random item-check order.
// The probability for item i is p_i * integral_0^1 product(j!=i)(1-p_j*x) dx.
// This handles the one-item limit without preferring whichever drop is listed
// first. Unknown conditional/accordion/bounty mechanics are not priced here.
float [int] smmPickpocketProbabilities(ItemDropRecord [int] drops,float bonus) {
	float [int] chances;
	float [int] result;
	foreach i, drop in drops {
		float chance;
		if (drop.type=="" || drop.type=="p") {
			float rate=drop.type=="p" && drop.rate==0 ? 5 : drop.rate;
			chance=min(1.0,max(0.0,rate*(1.0+bonus/100.0)/100.0));
		}
		chances[i]=chance;
	}
	foreach i, chance in chances {
		if (chance<=0) { result[i]=0; continue; }
		float [int] coefficients;
		coefficients[0]=chance;
		int degree;
		foreach j, other in chances if (j!=i && other>0) {
			degree+=1;
			for k from degree downto 1 coefficients[k]-=other*coefficients[k-1];
		}
		float probability;
		foreach k, coefficient in coefficients probability+=coefficient/(k+1.0);
		result[i]=min(1.0,max(0.0,probability));
	}
	return result;
}

float smmPickpocketIncrement(float stealChance,float normalDropChance,float price) {
	return min(1.0,max(0.0,stealChance))*(1.0-min(1.0,max(0.0,normalDropChance)))*max(0.0,price);
}

int monsterPickpocketIncrement(monster mob,float itemBonus,float pocketBonus) {
	ItemDropRecord [int] drops=normalized_item_drops_array(mob);
	float [int] chances=smmPickpocketProbabilities(drops,pocketBonus);
	float result;
	foreach i, drop in drops if (chances[i]>0) {
		float normal=drop.type=="p" ? 0 : drop.rate*(1.0+itemBonus/100.0)/100.0;
		result+=smmPickpocketIncrement(chances[i],normal,historical_price(drop.drop));
	}
	return result;
}

int monsterTotalMeatValue(monster mob, boolean conditionalDrops, float bonusItemDrop, float bonusMeatDrop,boolean pickpocket,float pocketBonus) {
	return monsterItemMeatValue(mob, conditionalDrops, bonusItemDrop) + monsterMeatDropValue(mob, bonusMeatDrop)
		+ (pickpocket ? monsterPickpocketIncrement(mob,bonusItemDrop,pocketBonus) : 0);
}

// Include the extra expected loot from a steal only when our current class or
// equipment can pickpocket. A stolen ordinary item cannot also drop on death.
int monsterTotalMeatValue(monster mob, boolean conditionalDrops, float bonusItemDrop, float bonusMeatDrop) {
	return monsterTotalMeatValue(mob,conditionalDrops,bonusItemDrop,bonusMeatDrop,canPickpocket(),numeric_modifier("Pickpocket Chance"));
}

int monsterBaseTotalMeatValue(monster mob, boolean conditionalDrops) {
	return monsterTotalMeatValue(mob, conditionalDrops, 0.0, 0.0,false,0.0);
}

int monsterCurrentTotalMeatValue(monster mob, boolean conditionalDrops) {
	return monsterTotalMeatValue(mob, conditionalDrops, item_drop_modifier(), meat_drop_modifier());
}



// returns the meat value dropped by the given location at the given item and meat drop level, pro-rated by appearance rate
int locationMeatValue(location aLocation, boolean conditionalDrops, float bonusItemDrop, float bonusMeatDrop) {
	float meatDrop = 0.0;
	foreach mob, rate in appearance_rates(aLocation) {
		if (rate < 0.0)
			rate = 0.0;
		meatDrop += (rate / 100.0) * monsterTotalMeatValue(mob, conditionalDrops, bonusItemDrop, bonusMeatDrop);
	}
	return meatDrop;
}

int locationBaseMeatValue(location aLocation, boolean conditionalDrops) {
	return locationMeatValue(aLocation, conditionalDrops, 0, 0);
}

int locationCurrentMeatValue(location aLocation, boolean conditionalDrops) {
	return locationMeatValue(aLocation, conditionalDrops, item_drop_modifier(), meat_drop_modifier());
}



monster [] monsterEconomics(boolean conditionalDrops, boolean doPrint) {
	monster [int] allmons;
	int idx;
	foreach amon in $monsters[]
		if (!amon.boss && amon.monsterCurrentTotalMeatValue(conditionalDrops) > 0)
			allmons[idx++] = amon;
	sort allmons by -value.monsterCurrentTotalMeatValue(conditionalDrops);
	if (doPrint)
	    foreach i, amon in allmons
			print(amon + " @ " + amon.monsterCurrentTotalMeatValue(conditionalDrops));
	return allmons;
}

monster [] monsterEconomics(boolean conditionalDrops) {
	return monsterEconomics(conditionalDrops, true);
}


monster [] copyableMonsterEconomics(boolean conditionalDrops, boolean doPrint) {
	monster [int] allmons;
	int idx;
	foreach amon in $monsters[]
		if (!amon.boss && amon.monsterCurrentTotalMeatValue(conditionalDrops) > 0 && isCopyable(amon))
			allmons[idx++] = amon;
	sort allmons by -value.monsterCurrentTotalMeatValue(conditionalDrops);
	if (doPrint)
	    foreach i, amon in allmons
			print(amon + " @ " + amon.monsterCurrentTotalMeatValue(conditionalDrops));
	return allmons;
}

monster [] copyableMonsterEconomics(boolean conditionalDrops) {
	return copyableMonsterEconomics(conditionalDrops, true);
}



// returns the given locations sorted by each location's total meat value
location [] locationEconomics(boolean [location] locations, boolean conditionalDrops, float itemBonus, float meatBonus, boolean doPrint) {
	location [int] alllocs;
	int idx;
	foreach aloc in locations
		if (isUnlocked(aloc) && aloc.locationMeatValue(conditionalDrops, itemBonus, meatBonus) > 0)
			alllocs[idx++] = aloc;
	sort alllocs by -value.locationMeatValue(conditionalDrops, itemBonus, meatBonus);
	if (doPrint)
	    foreach i, aloc in alllocs
			print(aloc + " @ " + aloc.locationMeatValue(conditionalDrops, itemBonus, meatBonus));
	return alllocs;
}

location [] locationBaseEconomics(boolean [location] locations, boolean conditionalDrops, boolean doPrint) {
	return locationEconomics(locations, conditionalDrops, 0, 0, doPrint);
}

location [] locationBaseEconomics(boolean conditionalDrops, boolean doPrint) {
	return locationBaseEconomics($locations[], conditionalDrops, doPrint);
}

location [] locationBaseEconomics(boolean conditionalDrops) {
	return locationBaseEconomics(conditionalDrops, true);
}

location [] locationCurrentEconomics(boolean [location] locations, boolean conditionalDrops, boolean doPrint) {
	return locationEconomics(locations, conditionalDrops, item_drop_modifier(), meat_drop_modifier(), doPrint);
}

location [] locationCurrentEconomics(boolean conditionalDrops, boolean doPrint) {
	return locationCurrentEconomics($locations[], conditionalDrops, doPrint);
}

location [] locationCurrentEconomics(boolean conditionalDrops) {
	return locationCurrentEconomics(conditionalDrops, true);
}



location [] shadowEconomics(boolean shouldPrint) {
	boolean [location] shadowLocs = {
		$location[Shadow Rift (Desert Beach)] : true,
		$location[Shadow Rift (Forest Village)] : true,
		$location[Shadow Rift (Mt. McLargeHuge)] : true,
		$location[Shadow Rift (Somewhere Over the Beanstalk)] : true,
		$location[Shadow Rift (Spookyraven Manor Third Floor)] : true,
		$location[Shadow Rift (The 8-Bit Realm)] : true,
		$location[Shadow Rift (The Ancient Buried Pyramid)] : true,
		$location[Shadow Rift (The Castle in the Clouds in the Sky)] : true,
		$location[Shadow Rift (The Distant Woods)] : true,
		$location[Shadow Rift (The Hidden City)] : true,
		$location[Shadow Rift (The Misspelled Cemetary)] : true,
		$location[Shadow Rift (The Nearby Plains)] : true,
		$location[Shadow Rift (The Right Side of the Tracks)] : true,
	};
	return locationEconomics(shadowLocs, false, item_drop_modifier() / 5, meat_drop_modifier() / 5, shouldPrint);
}

location [] shadowEconomics() {
	return shadowEconomics(true);
}



int smutOrcPervertProgress() {
	//return $location[The Smut Orc Logging Camp].turns_spent % 20;
	return to_int(get_property(kSmutOrcPervertProgressKey));
}

void setSmutOrcPervertProgress(int progress) {
	set_property(kSmutOrcPervertProgressKey, progress);
}


int sentientATMProgress() {
	return to_int(get_property(kSentientATMProgressKey));
}

void setSentientATMProgress(int progress) {
	set_property(kSentientATMProgressKey, progress);
}


int agoraProgress() {
	return to_int(get_property(kAgoraProgressKey));
}

void setAgoraProgress(int progress) {
	set_property(kAgoraProgressKey, progress);
}


void normalizeSmutOrcPervertProgress() {
	print("smut orc logging camp turns spent: " + $location[The Smut Orc Logging Camp].turns_spent);
}



int turnsSinceSausageGoblin() {
	return total_turns_played() - to_int(get_property("_lastSausageMonsterTurn"));
}


int maxTurnsToNextSausageGoblin() {
	int sausageFights = to_int(get_property("_sausageFights"));
// 	return 1 + (3 * numberOfSausageGoblins) + (max(0, numberOfSausageGoblins - 5) ^ 3);
	return 5 + sausageFights * 3 + max(0, sausageFights - 5) ** 3 - 1;
}


float chanceOfSausageGoblinNextTurn() {
	return (turnsSinceSausageGoblin() + 1.0) / (maxTurnsToNextSausageGoblin() + 1.0);
}


// aborts if we encounter a sausage goblin
boolean wantToGrindSausageGoblin() {
	if (!inRonin() && kCheckForLastSausageGoblinKey.get_property().to_boolean()) {
// 		print("turns since last sausage goblin: " + turnsSinceSausageGoblin() + ", chance of encounter: " + chanceOfSausageGoblinNextTurn() + "%");
		if (last_monster() == $monster[sausage goblin] && get_property("_backUpUses").to_int() < 11
			&& get_property("_sausageFights").to_float() >= (kSausagesToGet * (1.0/2.0))) // when we grind, we can encounter non-combats, so we want to wait until we've burned our largest +item buffs before grinding sausage goblins since they don't require a lot of +item
			return true;
	}
	return false;
}


// aborts if we encounter a sausage goblin
void checkForLastSausageGoblin() {
	if (!inRonin() && get_property(kCheckForLastSausageGoblinKey).to_boolean()) {
// 		print("turns since last sausage goblin: " + turnsSinceSausageGoblin() + ", chance of encounter: " + chanceOfSausageGoblinNextTurn() + "%");
		if (last_monster() == $monster[sausage goblin] && get_property("_backUpUses").to_int() < 11
			&& get_property("_sausageFights").to_float() >= (kSausagesToGet * (1.0/2.0)))
			abort("sausage goblin!");
	}
}



boolean isUnderwaterLocation(location aLocation) {
	switch (aLocation) {
		case $location[The Briny Deeps]:
		case $location[The Brinier Deepers]:
		case $location[The Briniest Deepests]:
		case $location[An Octopus's Garden]:
		case $location[The Wreck of the Edgar Fitzsimmons]:
		case $location[The Mer-Kin Outpost]:
		case $location[Anemone Mine]:
		case $location[The Marinara Trench]:
		case $location[The Dive Bar]:
		case $location[Madness Reef]:
		case $location[The Coral Corral]:
		case $location[The Skate Park]:
		case $location[The Caliginous Abyss]:
		case $location[Mer-kin Elementary School]:
		case $location[Mer-kin Library]:
		case $location[Mer-kin Gymnasium]:
		case $location[Mer-kin Colosseum]:
			return true;
	}

	return false;
}

int breatheWaterEffectTurns() {
	int breathWaterFor;
	breathWaterFor = max(breathWaterFor, have_effect($effect[Really Deep Breath]));
	breathWaterFor = max(breathWaterFor, have_effect($effect[Oxygenated Blood]));
	breathWaterFor = max(breathWaterFor, have_effect($effect[Pneumatic]));
	breathWaterFor = max(breathWaterFor, have_effect($effect[Driving Waterproofly]));
	breathWaterFor = max(breathWaterFor, have_effect($effect[Pumped Stomach]));
	breathWaterFor = max(breathWaterFor, have_effect($effect[Mer-kinny Flavor]));
	breathWaterFor = max(breathWaterFor, have_effect($effect[Hyperoxygenated Blood]));

	return breathWaterFor;
}

int breatheWaterTurns() {
    if (equipped_amount($item[crappy Mer-kin mask]) > 0
        || equipped_amount($item[Mer-kin gladiator mask]) > 0
        || equipped_amount($item[Mer-kin scholar mask]) > 0
        || equipped_amount($item[aerated diving helmet]) > 0
        || equipped_amount($item[old SCUBA tank]) > 0
        || equipped_amount($item[oxygenated eggnog helmet]) > 0
        || equipped_amount($item[The Crown of Ed the Undying]) > 0
        || equipped_amount($item[Elf Guard SCUBA tank]) > 0) {
        return kMaxInt;
    }
	return breatheWaterEffectTurns();
}

boolean canBreatheWater() {
	return breatheWaterTurns() > 0;
}


// The Robortender breathes water for the rest of the day once it has drunk a
// low tide martini or a Bloody Nora (KoL wiki, Underwater; Sacha, 2026-12-11).
// roboDrinks is KoLmafia's _roboDrinks list.
boolean robortenderBreathesWater(string roboDrinks) {
	string drinks = roboDrinks.to_lower_case();
	return drinks.contains_text("low tide martini") || drinks.contains_text("bloody nora");
}

int familiarBreatheWaterTurns(familiar companion) {
	// KoLmafia's familiar data (type "underwater") says which familiars breathe
	// water. A hand-written list here wrongly had the Robortender: on 2026-12-11
	// KoL refused An Octopus's Garden ("Wudolph wouldn't be able to breathe!").
	if (companion == $familiar[none] || companion.underwater) return kMaxInt; // no familiar has nothing to drown
	if (companion == $familiar[Robortender] && robortenderBreathesWater(get_property("_roboDrinks"))) return kMaxInt;

	// Familiar gear with KoLmafia's "Underwater Familiar" modifier.
	switch (familiar_equipped_equipment(companion)) {
		case $item[das boot]:
		case $item[little bitty bathysphere]:
		case $item[amphibious tophat]:
		case $item[gnomish swimmer's ears]:
			return kMaxInt;
	}

	// Only these effects carry "Underwater Familiar"; the character's own
	// breathing effects (Mer-kinny Flavor, Pneumatic, ...) do not. On
	// 2026-12-10 Mer-kinny Flavor was counted here, the Cat Burglar went to
	// The Dive Bar without das boot and KoL refused every turn.
	return max(have_effect($effect[Driving Waterproofly]), have_effect($effect[Wet Willied]));
}

boolean canMyFamiliarBreatheWater() { return familiarBreatheWaterTurns(my_familiar())>0; }



// hippy camp and orcish frat house locations are weird
location mysterious_island_camp(string camp) {
	assert(camp == "hippy" || camp == "frat", "incorrect param");
	location rval;

	string warProgress = get_property("warProgress");
	string sideDefeated = get_property("sideDefeated");

	if (warProgress == "unstarted" || warProgress == "started") {
		if (camp == "hippy")
			return $location[The Hippy Camp];
		else
			return $location[The Orcish Frat House];
	} else { // warProgress == "finished"
		if (camp == "hippy" && (sideDefeated == "hippies" || sideDefeated == "both"))
			return $location[The Hippy Camp (Bombed Back to the Stone Age)];
		else if (camp == "hippy")
			return $location[The Hippy Camp];
		else if (camp == "frat" && (sideDefeated == "fratboys" || sideDefeated == "both"))
			return $location[The Orcish Frat House (Bombed Back to the Stone Age)];
		else // frat, not defeated
			return $location[The Orcish Frat House];
	}
	return rval;
}



boolean freeGoofballsOffered(string page) {
	return page.contains_text("Take some goofballs (for free!)");
}

void getFreeGoofballs() {
	if (inCombat() || handling_choice()) return;
	string page=visit_url("tavern.php?place=susguy",false,false);
	if (!freeGoofballsOffered(page)) return;
	int before=item_amount($item[bottle of goofballs]);
	visit_url("tavern.php?action=buygoofballs",true,false);
	if (item_amount($item[bottle of goofballs])<=before)
		print("The free goofballs offer did not add goofballs; not retrying.","orange");
}



int fernswarthy_level() {
	string raw_fernswarthy_string = visit_url("/basement.php", true, false);
	matcher aMatcher = create_matcher("Fernswarthy's Basement, Level ([0-9]+)", raw_fernswarthy_string);
	if (!find(aMatcher)) return 0;
	return to_int(group(aMatcher, 1));
}



void getDefaultPastaThrall() {
	smmRPUseSkill($skill[bind spice ghost]);
}



// returns true if we detect that we have restarted mafia after running breakfast
// assumes Advanced Cocktail Crafting will be cast during breakfast
boolean haveRestartedMafia() {
	int cocktailCraftingDrops = my_session_items($item[coconut shell]) + my_session_items($item[little paper umbrella]) + my_session_items($item[magical ice cubes]);
	return cocktailCraftingDrops < 5 && get_property("breakfastCompleted").to_boolean();
}



int aerogelAttacheCaseItemDrops() {
	int dropsFromCocktailCrafting = (get_property("cocktailSummons").to_int() > 0 || haveRestartedMafia()) ? 5 : 0;
	return my_session_items($item[coconut shell]) + my_session_items($item[little paper umbrella]) + my_session_items($item[magical ice cubes]) - dropsFromCocktailCrafting;
}



item [] inventoryArray() {
	item [int] invItems;

	int i = 0;
	foreach it in get_inventory() {
		invItems[i] = it;
		i++;
	}
	return invItems;
}



void pull_high_quantity_items() {
	item [int] storage_items;

	int i = 0;
	foreach it in get_storage() {
		storage_items[i] = it;
		i++;
	}

	sort storage_items by -storage_amount(value);

	batch_open();
	foreach x, it in storage_items {
		int stored = storage_amount(it);
		if (stored > 2 * my_ascensions()) {
			print("pulling " + stored + " of " + it);
			take_storage(stored, it);
		}
	}
	boolean sexy = batch_close();
	print("pull batch successful: " + sexy);
}



// can the item be ground by the kramco sausage grinder
boolean is_grindable(item grind_test) {
	return item_amount(grind_test) > 2 * my_ascensions() && item_type(grind_test) != "food" && item_type(grind_test) != "booze";
}

void list_grindable_items() {
	int expensiveValue = 200;
	item [int] inv_items = inventoryArray();
	sort inv_items by -item_amount(value);

	foreach x, it in inv_items
		if (is_grindable(it) && get_price(it, 3) < expensiveValue && is_pvpable(it)) {
			print(item_amount(it) + " " + it);
		}
}


string boomboxSong(string command) {
	string [string] songs = {"giger":"Eye of the Giger", "spooky":"Eye of the Giger",
		"food":"Food Vibrations", "alive":"Remainin' Alive", "dr":"Remainin' Alive",
		"fists":"These Fists Were Made for Punchin'", "damage":"These Fists Were Made for Punchin'",
		"meat":"Total Eclipse of Your Meat", "silent":"", "off":""};
	return songs contains command ? songs[command] : "unknown";
}

boolean setBoombox(string boom) {
	boom=boom.to_lower_case();
	string wanted=boomboxSong(boom);
	if (wanted=="unknown") return false;
	if (get_property("boomBoxSong")==wanted) return true;
	if (!have_item($item[SongBoom&trade; BoomBox]) || get_property("_boomBoxSongsLeft").to_int()<=0) return false;
	return cli_execute("boombox "+boom) && get_property("boomBoxSong")==wanted;
}

void setDefaultBoombox() {
	setBoombox("food");
}

// Keep unknown/custom moods and an explicitly silent box unchanged.
string boomboxMoodChange(string mood,string currentSong,int changesLeft,boolean owned,boolean enabled) {
	if (!enabled || !owned || changesLeft<=0 || currentSong=="") return "";
	mood=mood.to_lower_case();
	string command=mood.contains_text("meat") ? "meat" : (mood.contains_text("item") ? "food" : "");
	return command!="" && boomboxSong(command)!=currentSong ? command : "";
}

boolean followMoodBoombox() {
	string configured=get_property("smm.boombox.followMood");
	string command=boomboxMoodChange(getMoodRaw(),get_property("boomBoxSong"),get_property("_boomBoxSongsLeft").to_int(),
		have_item($item[SongBoom&trade; BoomBox]),configured=="" || configured.to_boolean());
	return command=="" || setBoombox(command);
}

boolean shouldUseZeroLovePotion(string knownCode,int owned,int active,boolean statsConstrained) {
	return create_matcher("^0+$",knownCode).find() && owned>0 && active<=0 && !statsConstrained;
}

boolean useZeroLovePotionIfNeeded() {
	string configured=get_property("smm.lovePotion.autoUseZero");
	if (configured!="" && !configured.to_boolean()) return true;
	item potion=$item[Love Potion #XYZ];
	effect buff=$effect[Tainted Love Potion];
	boolean constrained=my_buffedstat($stat[muscle])<=100 || my_buffedstat($stat[mysticality])<=100 || my_buffedstat($stat[moxie])<=100;
	int before=item_amount(potion);
	if (!shouldUseZeroLovePotion(get_property("lovePotion"),before,have_effect(buff),constrained)) return true;
	return museumSafeUse(1,potion) && item_amount(potion)<before && have_effect(buff)>0;
}


record SmmUtilsState {
	string player;
	int ascension;
	familiar companion;
	item [slot] gear;
	string [int] goals;
	string mood;
	string boombox;
	string ccs;
	string battleAction;
	int autoattack;
};
SmmUtilsState [int] smmSavedStates;

boolean smmSameGoals(string [int] one,string [int] two) {
	if (count(one)!=count(two)) return false;
	foreach i, goal in one if (!(two contains i) || two[i]!=goal) return false;
	return true;
}

// Scoped to this interpreter. A stack lets library callers nest save/restore
// pairs without overwriting an outer caller's state.
boolean saveState() {
	if (inCombat() || handling_choice()) return false;
	SmmUtilsState state;
	state.player=my_id(); state.ascension=my_ascensions();
	state.companion=my_familiar();
	foreach sl in $slots[hat,weapon,off-hand,shirt,pants,back,acc1,acc2,acc3,familiar]
		state.gear[sl]=equipped_item(sl);
	state.goals=get_goals();
	state.mood=get_property("currentMood"); state.boombox=get_property("boomBoxSong");
	state.ccs=get_property("customCombatScript"); state.battleAction=get_property("battleAction");
	state.autoattack=get_auto_attack();
	smmSavedStates[count(smmSavedStates)]=state;
	return true;
}

boolean restoreState() {
	if (count(smmSavedStates)==0 || inCombat() || handling_choice()) return false;
	int index=count(smmSavedStates)-1;
	SmmUtilsState state=smmSavedStates[index];
	if (state.player!=my_id() || state.ascension!=my_ascensions()) return false;
	int [item] needed;
	foreach sl, gear in state.gear if (gear!=$item[none]) needed[gear]+=1;
	foreach gear, amount in needed if (available_amount(gear)<amount) return false;
	boolean ok=true;
	string [string] acquisition;
	foreach i, prop in split_string("autoSatisfyWithMall|autoSatisfyWithNPCs|autoSatisfyWithCoinmasters|autoSatisfyWithStash|autoSatisfyWithShop","\\|") {
		acquisition[prop]=get_property(prop); set_property(prop,false);
	}
	try {
		if (my_familiar()!=state.companion) ok=use_familiar(state.companion) && ok;
		// Remove a conflicting offhand before restoring a two-handed weapon.
		if (equipped_item($slot[weapon])!=state.gear[$slot[weapon]]) {
			if (equipped_item($slot[off-hand])!=$item[none]) ok=equip($slot[off-hand],$item[none]) && ok;
			ok=equip($slot[weapon],state.gear[$slot[weapon]]) && ok;
		}
		foreach sl, gear in state.gear
			if (equipped_item(sl)!=gear) ok=equip(sl,gear) && ok;
		if (get_property("currentMood")!=state.mood) ok=cli_execute("mood "+state.mood) && ok;
		if (get_property("boomBoxSong")!=state.boombox) {
			string command="unknown";
			foreach i, candidate in split_string("giger|food|alive|fists|meat|off","\\|")
				if (boomboxSong(candidate)==state.boombox) command=candidate;
			ok=setBoombox(command) && ok;
		}
		if (get_property("customCombatScript")!=state.ccs) set_property("customCombatScript",state.ccs);
		if (get_property("battleAction")!=state.battleAction) set_property("battleAction",state.battleAction);
		if (get_auto_attack()!=state.autoattack) set_auto_attack(state.autoattack);
		if (!smmSameGoals(get_goals(),state.goals)) {
			clearGoals();
			foreach i, goal in state.goals ok=cli_execute("goal add "+goal) && ok;
		}
		foreach sl, gear in state.gear if (equipped_item(sl)!=gear) ok=false;
		if (my_familiar()!=state.companion || get_property("currentMood")!=state.mood
			|| get_property("boomBoxSong")!=state.boombox || !smmSameGoals(get_goals(),state.goals)
			|| get_property("customCombatScript")!=state.ccs || get_property("battleAction")!=state.battleAction
			|| get_auto_attack()!=state.autoattack) ok=false;
	} finally {
		foreach prop, value in acquisition set_property(prop,value);
	}
	if (ok) remove smmSavedStates[index];
	return ok;
}



// set us up in the default state: goals, outfit, mood, boombox
void setDefaultKoLState() {
// 	wearDefaultOutfit(); // this really slows things down when doing the same thing over and over from the CLI
	clearGoals();
	max_mcd();
	setDefaultMood();
	setDefaultBoombox();
}



void checkIfRunningOut(item anItem, int runningOutThreshold) {
	int availableAmount = available_amount(anItem);
	if (availableAmount < runningOutThreshold)
		print("warning: running out of " + anItem + ", " + availableAmount + " available", "orange");
}



boolean useMoMifNeeded() {
	if (get_property("_milkOfMagnesiumUsed").to_boolean()) return true;
	fullAcquire($item[milk of magnesium]);
	return museumSafeUse(1, $item[milk of magnesium]);
}



boolean isMonday() {
	return itemDescription($item[Tuesday's ruby]).contains_text("+5% Muscle");
}



// ensures the given song buff can be cast right now
// returns true if it could make the room (or room already exists)
boolean ensureSongRoom(skill [] songsToPlay) {
	int roomNeeded = 0;
	skill [int] songsThatNeedSpace;
	foreach idx, song in songsToPlay {
		if (have_effect(to_effect(song)) == 0) {
			songsThatNeedSpace[roomNeeded] = song;
			roomNeeded++;
		}
	}
	if (roomNeeded == 0 || accordionSongsActive() + roomNeeded <= maxAccordionSongs())
		return true;

	skill [int] uneffectSongOrder = {
		1: $skill[The Ode to Booze],
		2: $skill[The Power Ballad of the Arrowsmith],
		3: $skill[The Magical Mojomuscular Melody],
		4: $skill[The Moxious Madrigal],
		5: $skill[Stevedave's Shanty of Superiority],
		6: $skill[The Psalm of Pointiness],
		7: $skill[Brawnee's Anthem of Absorption],
		8: $skill[Prelude of Precision],
		9: $skill[Cletus's Canticle of Celerity],
		10: $skill[Jackasses' Symphony of Destruction],
		11: $skill[Dirge of Dreadfulness],
		12: $skill[Benetton's Medley of Diversity],
		13: $skill[Elron's Explosive Etude],
		14: $skill[Aloysius' Antiphon of Aptitude],
		15: $skill[Ur-Kel's Aria of Annoyance],
		16: $skill[The Sonata of Sneakiness],
		17: $skill[Carlweather's Cantata of Confrontation],
		18: $skill[Chorale of Companionship],
		19: $skill[The Polka of Plenty],
		20: $skill[Fat Leon's Phat Loot Lyric],
		// never uneffect these
// 		21: $skill[Inigo's Incantation of Inspiration],
// 		22: $skill[Donho's Bubbly Ballad],
// 		23: $skill[The Ballad of Richie Thingfinder],
	};

	foreach idx, songToPlay in songsThatNeedSpace {
		print("uneffecting a song buff to make room for " + songToPlay, "green");

		// first, go through and uneffect in order a buff that isn't part of our mood
		foreach idx, aSong in uneffectSongOrder {
			if (roomNeeded == 0)
				return true;
			if (have_effect(to_effect(aSong)) > 0 && !inMood(aSong) && !arrayContains(songsToPlay, aSong)) {
				if (uneffect(aSong))
					roomNeeded--;
				else
					abort("failed uneffecting non-mood skill " + aSong + " to make room for " + songToPlay);
			}
		}

		// if we got here, we don't have a song that isn't in the current mood
		// go through in order and uneffect the first song we find
		foreach idx, aSong in uneffectSongOrder {
			if (roomNeeded == 0)
				return true;
			if (have_effect(to_effect(aSong)) > 0 && !arrayContains(songsToPlay, aSong)) {
				if (uneffect(aSong))
					roomNeeded--;
				else
					abort("failed uneffecting mood skill " + aSong + " to make room for " + songToPlay);
			}
		}
	}

	return roomNeeded == 0;
}

boolean ensureSongRoom(skill songToPlay) {
	skill [] songsToPlay = {songToPlay};
	return ensureSongRoom(songsToPlay);
}

boolean ensureSongRoom()  {
	return ensureSongRoom($skill[none]);
}


// ensure we can cast buff by uneffecting anything that would block it
boolean uneffectIfNeeded(skill buff) {
	if (isATSong(buff))
		return ensureSongRoom(buff);

	return true;
}


void shakeOffNonMoodSongs() {
	int [skill] activeSongs = activeSongs();
	int [skill] moodSongs = moodSongs();

	foreach aSkill in activeSongs {
		print("testing:  " + aSkill);
		if (!(moodSongs contains aSkill))
			uneffect(aSkill.to_effect());
	}
}



boolean use_skill_if_needed(int minimumNumberOfTurns, skill aSkill) {
	assert(aSkill != $skill[none], "use_skill_if_needed: no skill");

	boolean executed = true;
	effect theEffect = to_effect(aSkill);
	while (have_effect(theEffect) < minimumNumberOfTurns && executed) {
		int effectTurns = have_effect(theEffect);
		executed = smmRPUseSkill(1, aSkill); // verify the effect as native casts can report success without progress
		if (have_effect(theEffect) == effectTurns) // no extra turns_per_cast
			break;
	}

	if (have_effect(theEffect) < minimumNumberOfTurns)
		abort("unable to get enough " + theEffect);

	return executed;
}

boolean use_skill_if_needed(skill aSkill) {
	return use_skill_if_needed(1, aSkill);
}



// ensure we have enough buff space to play songToPlay and then insure we have minimumNumberOfTurns of the associated effect
// will try to avoid uneffecting buffs in the current mood
boolean songBuffIfNeededWithUneffect(skill songToPlay, int minimumNumberOfTurns) {
	uneffectIfNeeded(songToPlay);
	return use_skill_if_needed(minimumNumberOfTurns, songToPlay);
}


boolean useOdeToBoozeIfNeeded(int minTurns) {
	boolean success = songBuffIfNeededWithUneffect($skill[The Ode To Booze], minTurns);
	assert(!success || have_effect($effect[Ode to Booze]) >= minTurns, "didn't get enough ode to booze");
	return success;
}



// will Ode To Booze or milk of magnesium as necessary
// uses "drink", so will give a user-confirm warning when overdrinking
string cliStringToConsume(int quantity, item itemToConsume) {
	string rval;
	if (itemToConsume.fullness > 0) {
		if (!to_boolean(get_property("_milkOfMagnesiumUsed")))
			rval = "use milk of magnesium; ";
		return rval + "eat " + quantity + " " + itemToConsume;

	} else if (itemToConsume.inebriety > 0) {
		return "useOdeToBoozeIfNeeded (" + (itemToConsume.inebriety * quantity) + "); drink " + quantity + " " + itemToConsume;

	} else if (itemToConsume.spleen > 0)
		return "chew " + quantity + " " + itemToConsume;

	else
		return "use " + quantity + " " + itemToConsume;
}



// returns true iff the fullness, inebriety, and spleen of checkMe are less than the available fullness, inebriety, and spleen limits
boolean haveRoom(item checkMe) {
	if (checkMe.fullness > fullnessRoom())
		return false;
	if (checkMe.inebriety > inebrietyRoom())
		return false;
    if (checkMe.spleen > spleenRoom())
        return false;
	return true;
}


// consume (eat/drink/chew/use) any item.
// will Ode To Booze or milk of magnesium as necessary
// uses "drink", so will give a user-confirm warning when overdrinking
boolean smmConsumeSpaceTestMode;
int smmConsumeTestStomachRoom;
int smmConsumeTestSpleenRoom;
boolean smmConsumeFitsSpace(int quantity,item it,int stomach,int spleen) {
 if (quantity<1 || it==$item[none]) return false;
 return (it.fullness<=0 || quantity*it.fullness.to_float()<=stomach)
     && (it.spleen<=0 || quantity*it.spleen.to_float()<=spleen);
}
boolean smmConsumeFitsSpace(int quantity,item it) {
 return smmConsumeFitsSpace(quantity,it,smmConsumeSpaceTestMode ? smmConsumeTestStomachRoom : fullnessRoom(),
     smmConsumeSpaceTestMode ? smmConsumeTestSpleenRoom : spleenRoom());
}

boolean consume(int quantity, item itemToConsume) {
	print("consuming: " + quantity + " X " + itemToConsume, "green");
	if (!smmConsumeFitsSpace(quantity,itemToConsume)) return false;
	// Check finished inventory before optional milk/Ode preparation. Native
	// consumption must not source a refused deficit behind the callback.
	if (!smmConsumptionReady(quantity,itemToConsume,!smmItemKeptOnUse(itemToConsume))) return false;
	string epoch=smmRPEpoch();

	if (itemToConsume.fullness > 0) {
		useMoMifNeeded();
	} else if (itemToConsume.inebriety > 0) {
		useOdeToBoozeIfNeeded(itemToConsume.inebriety * quantity);
	}
	// Preparation may alter the state. Do not repeat Museum replenishment:
	// fresh copies were already funded above, relative to the original reserve.
	if (epoch!=smmRPEpoch() || !smmConsumeFitsSpace(quantity,itemToConsume) || !smmRPMayConsume(quantity,itemToConsume)) return false;
	if (smmAcquisitionBuyAdapter!="" && item_amount(itemToConsume)<(smmItemKeptOnUse(itemToConsume) ? 1 : quantity)) return false;
	if (itemToConsume.fullness>0) return eat(quantity,itemToConsume);
	if (itemToConsume.inebriety>0) return drink(quantity,itemToConsume);
	if (itemToConsume.spleen>0) return chew(quantity,itemToConsume);
	return use(quantity,itemToConsume);
}



// consume any item, one at a time, to achieve minimumNumberOfTurns of anEffect
// assumes itemToConsume actually gives anEffect
boolean consumeIfNeeded(item itemToConsume, effect anEffect, int minimumNumberOfTurns) {
	boolean executed = true;
	while (have_effect(anEffect) < minimumNumberOfTurns && executed) {
		int beforeEffect = have_effect(anEffect);
		executed = consume(1, itemToConsume);
		int afterEffect = have_effect(anEffect);
		if (beforeEffect == afterEffect) {
			print("consumeIfNeeded: not getting " + anEffect + " from " + itemToConsume + "!", "red");
			executed = false;
		}
	}
	return executed;
}

// consume any item, one at a time, to achieve minimumNumberOfTurns of its effect
boolean consumeIfNeeded(item itemToConsume, int minimumNumberOfTurns) {
    boolean executed = true;
    effect anEffect = effect_modifier(itemToConsume, "Effect");
	print("looks like effect of " + itemToConsume + " is " + anEffect);
    while (have_effect(anEffect) < minimumNumberOfTurns && executed) {
        int beforeEffect = have_effect(anEffect);
        executed = consume(1, itemToConsume);
        int afterEffect = have_effect(anEffect);
        if (beforeEffect == afterEffect) {
            print("consumeIfNeeded: not getting " + anEffect + " from " + itemToConsume + "!", "red");
            executed = false;
        }
    }
    return executed;
}

boolean use_if_needed(item itemToUse, effect anEffect, int minimumNumberOfTurns) {
	return consumeIfNeeded(itemToUse, anEffect, minimumNumberOfTurns);
}


boolean consumeIfNeededWithUneffect(item itemToConsume, effect anEffect, int minimumNumberOfTurns) {
	if (to_skill(anEffect) != $skill[none] && !uneffectIfNeeded(to_skill(anEffect)))
		abort("consumeIfNeededWithUneffect");
	return consumeIfNeeded(itemToConsume, anEffect, minimumNumberOfTurns);
}


// consume each item in the array, one at a time, to achieve minimumNumberOfTurns of its effect
// returns true if all items' effects were achieved to minimumNumberOfTurns, false otherwise.
boolean consumeIfNeeded(item[] itemsToConsume, int minimumNumberOfTurns) {
    boolean allExecuted = true;
    foreach idx, itemToConsume in itemsToConsume {
        boolean executed = consumeIfNeeded(itemToConsume, minimumNumberOfTurns);
        if (!executed) {
            allExecuted = false;
        }
    }
    return allExecuted;
}



// executes the given string in the cli until anEffect has minimumNumberOfTurns
boolean cli_execute_if_needed(string executeString, effect anEffect, int minimumNumberOfTurns) { // #cliExecuteIfNeeded #cli_execute_if_required
	if (to_skill(anEffect) != $skill[none] && !uneffectIfNeeded(to_skill(anEffect)))
		abort("cli_execute_if_needed");

	boolean executed = true;
	int turnsOfEffect = have_effect(anEffect);
	while (turnsOfEffect < minimumNumberOfTurns && executed) {
		executed = cli_execute(executeString);
		int newTurnsOfEffect = have_effect(anEffect);
		if (turnsOfEffect == newTurnsOfEffect)
			return false;
		else
			turnsOfEffect = newTurnsOfEffect;
	}
	return executed;
}

boolean cli_execute_if_needed(string executeString, effect anEffect) {
	return cli_execute_if_needed(executeString, anEffect, 1);
}



// ensures the given buff's effect has minimumNumberOfTurns
// will uneffect anything that interfere's with casting buff
boolean buffIfNeededWithUneffect(skill buff, int minimumNumberOfTurns) {
	return songBuffIfNeededWithUneffect(buff, minimumNumberOfTurns);
}

boolean buffIfNeededWithUneffect(skill buff) {
	return songBuffIfNeededWithUneffect(buff, 1);
}



// gets anEffect from either using anItem or from casting aSkill
// will always use aSkill if it is non-none
boolean getEffectIfNeededWithUneffect(effect anEffect, item anItem, skill aSkill, int minimumNumberOfTurns) {
	if (aSkill != $skill[none])
		return buffIfNeededWithUneffect(aSkill, minimumNumberOfTurns); // anEffect is only needed if we're using an item
	else
		return consumeIfNeededWithUneffect(anItem, anEffect, minimumNumberOfTurns);
}



void buffColdRes(AnalyzeRecord [item] itemsToAnalyze, int buffTurnsNeeded, int maxMeatcostPerBuffTurn) {
	item [int] sortArray;
	int ctr = 0;
	foreach it in itemsToAnalyze {
		sortArray[ctr] = it;
		ctr += 1;
	}
	sort sortArray by costPerBuffPerTurn(value, itemsToAnalyze[value].buffAmount, itemsToAnalyze[value].duration, itemsToAnalyze[value].opportunityCost);

	// CHOOSE BUFFS TO USE
	int totalBuffs;
	int totalCostPerTurn;
	string htmlOutput = "<table><th>Item</th><th>current turns</th><th>buff amount</th><th>duration</th><th>effect</th><th>cost per buff turn</th><th></tr>\n";
	for idx from 0 to count(sortArray) - 1 {
		item anItem = sortArray[idx];
		int costPerBuffTurn = costPerBuffPerTurn(anItem, itemsToAnalyze[anItem].buffAmount, itemsToAnalyze[anItem].duration, itemsToAnalyze[anItem].opportunityCost);
		string textColour = "blue";
		if (costPerBuffTurn <= maxMeatcostPerBuffTurn) {
			textColour = "green";
			totalBuffs += itemsToAnalyze[anItem].buffAmount;
			totalCostPerTurn += costPerBuffTurn * itemsToAnalyze[anItem].buffAmount;
		}

// 		print(anItem + " (current turns: " + have_effect(itemsToAnalyze[anItem].theEffect) + ", buffs for: " + itemsToAnalyze[anItem].buffAmount + (itemsToAnalyze[anItem].buffIsPercentBased ? "%" : "")
// 			+ ", " + itemsToAnalyze[anItem].duration + " turns, effect: " + itemsToAnalyze[anItem].theEffect + ") @ "
// 			+ costPerBuffTurn + " / buff" + (itemsToAnalyze[anItem].buffIsPercentBased ? " percentage" : "")
// 			+ " / duration", textColour);
		htmlOutput += "<tr><td>" + anItem + "</td><td>" + have_effect(itemsToAnalyze[anItem].theEffect)
			+ "</td><td>" + itemsToAnalyze[anItem].buffAmount + (itemsToAnalyze[anItem].buffIsPercentBased ? "%" : "")
			+ "</td><td>" + itemsToAnalyze[anItem].duration + "</td><td>" + itemsToAnalyze[anItem].theEffect
			+ "</td><td>" + costPerBuffTurn + "</td></tr>\n";
	}

	htmlOutput += "</table>\n";
	print_html(htmlOutput);

	if (totalBuffs == 0)
		abort("no buffs were chosen, try raising maxMeatcostPerBuffTurn");
	print("current Cold Resistance: " + numeric_modifier("Cold Resistance"), "blue");
	print("total cost: " + totalCostPerTurn + "/turn, total buff: " + totalBuffs + ", total cost/buff/turn: " + (totalCostPerTurn / totalBuffs), "blue");

	// BUFF UP
	if (!smmUtilsConfirm("Proceed under the following circumstances?\nTotal buff cost: " + totalCostPerTurn + ", total buff: "
		+ totalBuffs + "%, total cost per buff percent: " + (totalCostPerTurn / totalBuffs)
		+ " meat\nTurn cost: " + (kTurnValue * 30) + " -- total cost per buff: "
		+ totalCostPerTurn + "\n", false))
		abort();

	// ACQUIRE AND CONSUME ITEMS
	foreach idx, anItem in sortArray {
		int costPerBuffPerTurn = costPerBuffPerTurn(anItem, itemsToAnalyze[anItem].buffAmount, itemsToAnalyze[anItem].duration, itemsToAnalyze[anItem].opportunityCost);
		if (costPerBuffPerTurn <= maxMeatcostPerBuffTurn) {
			int amt = ceil(buffTurnsNeeded.to_float() / itemsToAnalyze[anItem].duration);
			if (fullAcquire(anItem, amt) < amt) {
				abort("could not acquire consumable: " + anItem);
			}
			consumeIfNeededWithUneffect(anItem, itemsToAnalyze[anItem].theEffect, buffTurnsNeeded);
		}
	}
}



string coldResBuffMakeClickableCommand(string command, string title) {
	return "<strong style=\"color:blue;\"><a href=\"KoLmafia/sideCommand?cmd=" + command.url_encode() + "&pwd=" + my_hash() + "\">" + title + "</a></strong>";
}

void coldResBuff(AnalyzeRecord [item] coldResItemsToAnalyze, int buffTurnsNeeded) {
	// SPECIAL CASES
	// Frosty Hand -- cargo pocket
	// KGB
	// pillkeeper

	item [int] sortArray;
	item [effect] effectMap;
	int ctr = 0;
	foreach it in coldResItemsToAnalyze {
		sortArray[ctr] = it;
		effectMap[coldResItemsToAnalyze[it].theEffect] = it;
		ctr += 1;
	}
	sort sortArray by costPerBuffPerTurn(value, coldResItemsToAnalyze[value].buffAmount, coldResItemsToAnalyze[value].duration, coldResItemsToAnalyze[value].opportunityCost);

	// CHOOSE BUFFS TO USE
	int buffCurrentlyOn;
	int newBuffs;
	int totalCost;
	int currentColdRes = numeric_modifier("Cold Resistance");
	string htmlOutput = "<html><head><style>table, td {border:none; border-collapse:collapse; padding:0px;}; th {border:1px}</style></head><body>"
		+ "<table><tr><th>Amount</th><th>Item (click to use 1)</th><th>Price</th><th>current turns</th><th>buff amount</th><th>duration</th><th>effect</th><th>cost per buff turn</th><th># needed</th><th>one less</th></tr>\n";

	// first, get the current state and calculate the items we need to maintain it for buffTurnsNeeded
	int [item] itemsNeeded; // item to number of turns needed
	for idx from 0 to count(sortArray) - 1 {
		item theItem = sortArray[idx];
		int costPerBuffTurn = costPerBuffPerTurn(theItem, coldResItemsToAnalyze[theItem].buffAmount, coldResItemsToAnalyze[theItem].duration, coldResItemsToAnalyze[theItem].opportunityCost);
		effect theEffect = coldResItemsToAnalyze[theItem].theEffect;
		string textColour = "#ADD8E6";
		if (have_effect(theEffect) > 0) {
			itemsNeeded[theItem] = buffTurnsNeeded - have_effect(theEffect);
			buffCurrentlyOn += coldResItemsToAnalyze[theItem].buffAmount;
			textColour = "#90ee90";
		} else {
			itemsNeeded[theItem] = buffTurnsNeeded;
			newBuffs += coldResItemsToAnalyze[theItem].buffAmount;
		}
		int numberNeeded = max(ceil(itemsNeeded[theItem].to_float() / coldResItemsToAnalyze[theItem].duration), 0);
		totalCost += numberNeeded * mall_price(theItem);

// 		print(theItem + " (current turns: " + have_effect(coldResItemsToAnalyze[theItem].theEffect)
// 			+ ", buffs for: " + coldResItemsToAnalyze[theItem].buffAmount + (coldResItemsToAnalyze[theItem].buffIsPercentBased ? "%" : "")
// 			+ ", " + coldResItemsToAnalyze[theItem].duration + " turns, effect: " + coldResItemsToAnalyze[theItem].theEffect + ") @ "
// 			+ costPerBuffTurn + " / buff" + (coldResItemsToAnalyze[theItem].buffIsPercentBased ? " percentage" : "")
// 			+ " / duration. Planning to consume " + numberNeeded, textColour);
		string activate1String = cliStringToConsume(1, theItem);
		if (coldResItemsToAnalyze[theItem].activationString != "")
			activate1String = to_string(1, coldResItemsToAnalyze[theItem].activationString);
		string activateAllString = coldResItemsToAnalyze[theItem].activationString == "" ? cliStringToConsume(numberNeeded, theItem) : to_string(numberNeeded, coldResItemsToAnalyze[theItem].activationString);
		string activateAllLessOneString = coldResItemsToAnalyze[theItem].activationString == "" ? cliStringToConsume(numberNeeded - 1, theItem) : to_string(numberNeeded - 1, coldResItemsToAnalyze[theItem].activationString);
		htmlOutput += "<tr style='background-color: " + textColour + "'><td>"
			+ available_amount(theItem) + "</td><td>"
			+ coldResBuffMakeClickableCommand(activate1String, coldResItemsToAnalyze[theItem].activationString == "" ? theItem.to_string() : activate1String) + "</td><td>"
			+ mall_price(theItem) + "</td><td>"
			+ have_effect(coldResItemsToAnalyze[theItem].theEffect)+ "</td><td>"
			+ coldResItemsToAnalyze[theItem].buffAmount + (coldResItemsToAnalyze[theItem].buffIsPercentBased ? "%" : "") + "</td><td>"
			+ coldResItemsToAnalyze[theItem].duration + "</td><td>" + coldResItemsToAnalyze[theItem].theEffect+ "</td><td>"
			+ costPerBuffTurn + "</td><td>"
			+ coldResBuffMakeClickableCommand(activateAllString, numberNeeded.to_string()) + "</td><td>"
			+ (numberNeeded > 0 ? coldResBuffMakeClickableCommand(activateAllLessOneString, to_string(numberNeeded - 1)) : "") + "</td></tr>\n";
	}

	htmlOutput += "</table></body></html>\n";
	print_html(htmlOutput);
	print_html("<html></html>"); // clears screen thrash from my seemingly well-formed HTML

	int baseColdRes = currentColdRes - buffCurrentlyOn; // the cold res minus the buffs we're managing

	// BUFF UP
// 	if (!smmUtilsConfirm("Proceed under the following circumstances?\nTotal buff cost: " + totalCost + ", total buff: "
// 		+ (buffCurrentlyOn + newBuffs) + ", total cost per buff: " + (totalCost / (buffCurrentlyOn + newBuffs))
// 		+ " meat\nTOTAL COST: " + totalCost, false))
// 		abort("user aborted");
//
// 	// ACQUIRE AND CONSUME ITEMS
// 	foreach theItem, amount in itemsNeeded {
// 		int numberNeeded = ceil(amount.to_float() / coldResItemsToAnalyze[theItem].duration);
// 		if (fullAcquire(theItem, numberNeeded) < numberNeeded) {
// 			abort("could not acquire consumable: " + theItem);
// 		}
// 		consumeIfNeededWithUneffect(theItem, coldResItemsToAnalyze[theItem].theEffect, amount);
// 	}
}


void autoColdResBuff(AnalyzeRecord [item] coldResItemsToAnalyze) {
	int longestEffect;
	int totalTurnsForAverage, effectsForAverage;
	foreach theItem, ar in coldResItemsToAnalyze {
		int effectDuration = have_effect(ar.theEffect);
		if (effectDuration > 0) {
			totalTurnsForAverage += effectDuration;
			effectsForAverage++;
		}
		if (effectDuration > longestEffect)
			longestEffect = effectDuration;
	}
	if (effectsForAverage == 0)
		abort("no existing cold res buffs, use coldResBuff(int buffTurnsNeeded)");
	int averageEffect = totalTurnsForAverage / effectsForAverage;
	coldResBuff(coldResItemsToAnalyze, averageEffect);
}



// sorted by cost/turn/weight buffed
float [item] potionsThatBuffFamWt(boolean shouldPrint) {
	item [int] sortArray;
	int ctr;
	float [item] rval;

	// marshal the data
	foreach idx, it in allPotions() {
		effect potEff = effect_modifier(it, "effect");
		if (potEff.numeric_modifier("Familiar Weight") > 0.0) {
			sortArray[ctr++] = it;
		}
	}

	sort sortArray by -(value.current_historical_price() / value.numeric_modifier("Effect Duration") / value.effect_modifier("effect").numeric_modifier("Familiar Weight"));

	foreach idx, it in sortArray {
		effect potEff = it.effect_modifier("effect");
		float duration = it.numeric_modifier("Effect Duration");
		int weightBuff = potEff.numeric_modifier("Familiar Weight");
		float price = it.current_historical_price();
		float costPerTurnPerWeight = price / duration / weightBuff;
		cprint(shouldPrint, it + ": " + potEff + "@" + price + " -- cost per turn per weight: " + costPerTurnPerWeight + " -- effect " + potEff + " modifiers: " + potEff.string_modifier("Modifiers"));
		rval[it] = costPerTurnPerWeight;
	}

	return rval;
}



// returns a sorted list of consumables that buff the given modifier name
// list is sorted by buff per meat per turn
// does not consider untradeable items
AnalyzeRecord [item] consumablesToAnalyze(string modifierName, boolean shouldPrint) {
	AnalyzeRecord [item] rval, tempArray;
	item [int] sortableItems;
	int i;

	foreach it in $items[] {
		effect anEffect = effect_modifier(it, "Effect");
		if (anEffect == $effect[none]) continue;
		int buffAmount = numeric_modifier(anEffect, modifierName);

		if ((it.isPotion() || it.isFood() || it.isBooze() || it.isSpleen()) && buffAmount > 0) {
			int price = it.historical_price();
			if (price == 0) continue;
			int cost = it.opportunityCostToConsume();
			int duration = numeric_modifier(it, "Effect Duration");
			float rate = it.costPerBuffPerTurn(buffAmount, duration, cost);

			tempArray[it] = new AnalyzeRecord(buffAmount, false, duration, cost, anEffect);
			sortableItems[i++] = it;
        }
    }

	sort sortableItems by tempArray[value].opportunityCost / (tempArray[value].buffAmount * tempArray[value].duration);

	cprint(shouldPrint, modifierName + " buffs (orange means not currently enough room to consume):");
	foreach idx, it in sortableItems {
		effect anEffect = tempArray[it].theEffect;
		int buffAmount = tempArray[it].buffAmount;
		int price = it.historical_price();
		int cost = tempArray[it].opportunityCost;
		int duration = tempArray[it].duration;
		float rate = it.costPerBuffPerTurn(buffAmount, duration, cost);

		string colour = "green", consumeString = "";
		if (!haveRoom(it)) colour = "orange";
		if (it.isFood()) consumeString = " (and stomach " + it.fullness + ")";
		if (it.isBooze()) consumeString = " (and liver " + it.inebriety + ")";
		if (it.isSpleen()) consumeString = " (and spleen " + it.spleen + ")";
		cprint(shouldPrint, it + " +" + buffAmount + " for " + duration + " turns@" + (price+cost) + " meat" + consumeString + " -- " + rate + " meat/buff/turns", colour);

		rval[it] = new AnalyzeRecord(buffAmount, false, duration, cost, anEffect);
    }

	return rval;
}

AnalyzeRecord [item] consumablesToAnalyze(string modifierName) {
    return consumablesToAnalyze(modifierName, true);
}



string consumableBuffMakeClickableCommand(string command, string title) {
	return "<strong style=\"color:blue;\"><a href=\"KoLmafia/sideCommand?cmd=" + command.url_encode() + "&pwd=" + my_hash() + "\">" + title + "</a></strong>";
}

// print a sorted list of consumables that we are interested in
void printConsumableBuffs(AnalyzeRecord [item] consumablesToPrint, int buffTurnsNeeded) {
	int buffCurrentlyOn;
	int newBuffs;
	int totalCost;
	string htmlOutput = "<html><head><style>table, td {border:none; border-collapse:collapse; padding:0px;}; th {border:1px}</style></head><body>"
		+ "<table><tr><th>Amount</th><th>Item (click to use 1)</th><th>Price</th><th>Opportunity Cost</th><th>current turns</th><th>buff amount</th><th>duration</th><th>effect</th><th>cost per buff turn</th><th># needed</th><th>one less</th></tr>\n";

	// first, get the current state and calculate the items we need to maintain it for buffTurnsNeeded
	int [item] itemsNeeded; // item to number of turns needed
	foreach theItem, ar in consumablesToPrint {
		int costPerBuffTurn = costPerBuffPerTurn(theItem, ar.buffAmount, min(ar.duration, buffTurnsNeeded), ar.opportunityCost);
		effect theEffect = ar.theEffect;
		string textColour = "#ADD8E6";
		if (have_effect(theEffect) > 0) {
			itemsNeeded[theItem] = buffTurnsNeeded - have_effect(theEffect);
			buffCurrentlyOn += ar.buffAmount;
			textColour = "#90ee90";
		} else {
			itemsNeeded[theItem] = buffTurnsNeeded;
			newBuffs += ar.buffAmount;
		}
		int numberNeeded = max(ceil(itemsNeeded[theItem].to_float() / consumablesToPrint[theItem].duration), 0);
		totalCost += numberNeeded * mall_price(theItem);

		string activate1String = cliStringToConsume(1, theItem);
		if (ar.activationString != "")
			activate1String = to_string(1, ar.activationString);
		string activateAllString = ar.activationString == "" ? cliStringToConsume(numberNeeded, theItem) : to_string(numberNeeded, consumablesToPrint[theItem].activationString);
		string activateAllLessOneString = ar.activationString == "" ? cliStringToConsume(numberNeeded - 1, theItem) : to_string(numberNeeded - 1, consumablesToPrint[theItem].activationString);
		htmlOutput += "<tr style='background-color: " + textColour + "'><td>"
			+ available_amount(theItem) + "</td><td>"
			+ consumableBuffMakeClickableCommand(activate1String, ar.activationString == "" ? theItem.to_string() : activate1String) + "</td><td>"
			+ mall_price(theItem) + "</td><td>"
			+ ar.opportunityCost + "</td><td>"
			+ have_effect(ar.theEffect) + "</td><td>"
			+ ar.buffAmount + (ar.buffIsPercentBased ? "%" : "") + "</td><td>"
			+ ar.duration + "</td><td>" + ar.theEffect+ "</td><td>"
			+ costPerBuffTurn + "</td><td>"
			+ consumableBuffMakeClickableCommand(activateAllString, numberNeeded.to_string()) + "</td><td>"
			+ (numberNeeded > 0 ? consumableBuffMakeClickableCommand(activateAllLessOneString, to_string(numberNeeded - 1)) : "") + "</td></tr>\n";
	}

	htmlOutput += "</table></body></html>\n";
	print_html(htmlOutput);
	print_html("<html></html>"); // clears screen thrash from my seemingly well-formed HTML
}


void showConsumableBuffs(string modifierName, int buffTurnsNeeded, int maxCostPerBuffPerTurn) {
	AnalyzeRecord [item] consumablesToPrint;
	AnalyzeRecord [item] consumablesToAnalyze = consumablesToAnalyze(modifierName, false);

	// we have to resort the array because we limit duration to buffTurnsNeeded or less, which affects the cost per buff per turn
	item [int] sortArray;
	int idx = 0;
	foreach it in consumablesToAnalyze
		sortArray[idx++] = it;
	sort sortArray by costPerBuffPerTurn(value, consumablesToAnalyze[value].buffAmount, min(consumablesToAnalyze[value].duration, buffTurnsNeeded), consumablesToAnalyze[value].opportunityCost);
	foreach idx, it in sortArray
		consumablesToPrint[it] = consumablesToAnalyze[it];

	printConsumableBuffs(consumablesToPrint, buffTurnsNeeded);
}


// given a list of consumables we're interested in consuming and the number of turns we need to buff for, returns the cost of purchasing all the needed consumables.
int consumablesCost(AnalyzeRecord [item] consumablesToAnalyze, int buffTurnsNeeded) {
	int totalCost = 0;
	foreach it, ar in consumablesToAnalyze {
		effect anEffect = effect_modifier(it, "Effect");
		int numberNeeded = max(ceil((buffTurnsNeeded.to_float() - have_effect(anEffect)) / ar.duration), 0);
		totalCost += numberNeeded * mall_price(it);
	}
	return totalCost;
}


// given a list of consumables and the number of turns we need their buffs for and a maximum cost per buff per turn,
// return a list of consumables that cost less than maxCostPerBuffPerTurn sorted by cost per buff per turn
AnalyzeRecord [item] consumablesBuffToApply(AnalyzeRecord [item] consumablesToAnalyze, int buffTurnsNeeded, int maxCostPerBuffPerTurn) {
	AnalyzeRecord [item] rval;
	item [int] sortArray;
	int idx = 0;

	foreach it in consumablesToAnalyze
		sortArray[idx++] = it;

	sort sortArray by costPerBuffPerTurn(value, consumablesToAnalyze[value].buffAmount, min(consumablesToAnalyze[value].duration, buffTurnsNeeded), consumablesToAnalyze[value].opportunityCost);

	foreach i, theItem in sortArray {
		AnalyzeRecord ar = consumablesToAnalyze[theItem];
		int costPerBuffTurn = costPerBuffPerTurn(theItem, ar.buffAmount, min(ar.duration, buffTurnsNeeded), ar.opportunityCost);
		if (costPerBuffTurn <= maxCostPerBuffPerTurn) {
			rval[theItem] = ar;
		}
	}

	return rval;
}


// determine how long we should be buffing for by looking at the list of our currently active buffs which affect the modifier we're interested in and selecting the longest
// ignores any effect with a number of turns over 900 as those are likely only limited by MP
int determineBuffDuration(string modifierName) {
    int longestEffect = 0;
    foreach anEffect, effectDuration in my_effects() {
        if (numeric_modifier(anEffect, modifierName) > 0) {
            if (effectDuration > 0 && effectDuration <= 900) {
                if (effectDuration > longestEffect) {
                    longestEffect = effectDuration;
                }
            }
        }
    }
    return longestEffect;
}


boolean applyConsumablesBuff(string modifierName, int buffDuration, int maxCostPerBuffPerTurn) {
	AnalyzeRecord [item] consumables = consumablesToAnalyze(modifierName, false);
	AnalyzeRecord [item] consumablesBuffToApply = consumablesBuffToApply(consumables, buffDuration, maxCostPerBuffPerTurn);

	int totalCost = consumablesCost(consumablesBuffToApply, buffDuration);
	print("Consumables that buff " + modifierName + ", planning to buff for " + buffDuration + " turns at a cost of " + maxCostPerBuffPerTurn + " meat maximum per buff per turn, total cost: " + totalCost + " or " + (totalCost / buffDuration) + "/turn");
	if (!smmUtilsConfirm("Do you want to proceed applying the listed buffs at a cost of " + totalCost + "?", true)) {
		print("Operation cancelled by user.", "red");
		return false;
	}

	int i;
	item[int] buffitList;
	foreach it, ar in consumablesBuffToApply
		buffitList[i++] = it;

	return consumeIfNeeded(buffitList, buffDuration);
}

boolean autoConsumablesBuff(string modifierName, int maxCostPerBuffPerTurn) {
	int buffDuration = max(1, determineBuffDuration(modifierName));
	return applyConsumablesBuff(modifierName, buffDuration, maxCostPerBuffPerTurn);
}



// -------------------------------------
// CLASS UTILITIES
// -------------------------------------

int infernalSealFights() {
	if (my_class() != $class[seal clubber]) return 0;
	int baseSealSummons = 5;
	if (have_item($item[Claw of the Infernal Seal])) baseSealSummons += 5;
	return baseSealSummons - to_int(get_property("_sealsSummoned"));
}



// -------------------------------------
// END GAME UTILITIES
// -------------------------------------

// Parse a single raid-log snapshot. Unknown or incomplete sections are omitted.
int [location] endGameTurnsSpent(string aPage) {
	int [location] rval;

	// dreadsylvania
	matcher m = create_matcher("Your clan has defeated <b>([\\d,]*)</b> monster\\\(s\\\) in the ([\\w]+)", aPage);
	while (m.find()) {
		int killCount = m.group(1).to_int();
		string locString = m.group(2);
		location killLoc = to_location("dreadsylvanian " + (locString == "Forest" ? "Woods" : locString));
		if (killLoc != $location[none]) rval[killLoc] = killCount;
	}

	// hobopolis
	foreach idx, dungeon in xpath(aPage, "//div[@id='Hobopolis']") {
		location hoboLocation = $location[none];
		// Work within normalized, scoped HTML. HtmlCleaner's limited XPath
		// lacks sibling axes; its wildcard descendants aren't in document order.
		// Match headings/logs together through any layout wrappers instead.
		matcher sections = create_matcher("(?s)<p\\b[^>]*>(.*?)</p>|<blockquote\\b[^>]*>(.*?)</blockquote>", dungeon);
		while (sections.find()) {
			if (sections.group(0).starts_with("<p")) {
				string heading = entity_decode(replace_all(create_matcher("(?s)<[^>]*>", sections.group(1)), ""));
				heading = replace_all(create_matcher("^\\s+|\\s+$", heading), "");
				hoboLocation = $location[none];
				if (heading.length() > 1 && heading.ends_with(":"))
					hoboLocation = kEndGameNameToLocationMap[substring(heading, 0, heading.length() - 1)];
				continue;
			}
			if (hoboLocation == $location[none]) continue;
			int turnsTaken = 0;
			matcher hoboMatcher = create_matcher("\\(([0-9,]+) turns?\\)", sections.group(2));
			while (find(hoboMatcher)) turnsTaken += hoboMatcher.group(1).to_int();
			rval[hoboLocation] = turnsTaken;
			hoboLocation = $location[none];
		}
	}

	// slimetube
	string [int] slimetubeCompletion = xpath(aPage, '//div[@id="SlimeTube"]//center//center/b/text()'
	                                         );
	if (count(slimetubeCompletion) < 1) {
		rval[$location[The Slime Tube]] = 0;
	} else
		rval[$location[The Slime Tube]] = slimetubeCompletion[0].to_int();

	return rval;
}

// One server request for all three dungeons.
int [location] endGameTurnsSpent() {
	return endGameTurnsSpent(visit_url("clan_raidlogs.php"));
}


int [location] dreadsylvaniaTurnsSpent(int [location] turnsSpent) {
	int [location] dreadLocs;
	foreach idx, dreadLoc in kDreadLocs {
		dreadLocs[dreadLoc] = turnsSpent[dreadLoc];
	}
	return dreadLocs;
}

int dreadsylvaniaTotalTurnsSpent(int [location] turnsSpent) {
	int dreadTurns;
	foreach idx, dreadLoc in kDreadLocs {
		dreadTurns += turnsSpent[dreadLoc];
	}
	return dreadTurns;
}

int [location] hobopolisTurnsSpent(int [location] turnsSpent) {
	int [location] hoboLos;
	foreach idx, hoboLo in kHoboLos {
		hoboLos[hoboLo] = turnsSpent[hoboLo];
	}
	return hoboLos;
}

int hobopolisTotalTurnsSpent(int [location] turnsSpent) {
	int hoboTurns;
	foreach idx, hoboLo in kHoboLos {
		hoboTurns += turnsSpent[hoboLo];
	}
	return hoboTurns;
}



void printTurnsSpent(int [location] turnsSpent) {
	int total;
	foreach aLocation, spent in turnsSpent {
		print(aLocation + ": " + spent, "green");
		total += spent;
	}
	print("TOTAL turns spent: " + total, "green");
}


void printDreadsylvaniaTurnsSpent(int [location] turnsSpent) {
	printTurnsSpent(dreadsylvaniaTurnsSpent(turnsSpent));
}

void printDreadsylvaniaTurnsSpent() {
	printDreadsylvaniaTurnsSpent(endGameTurnsSpent());
}


void printHobopolisTurnsSpent(int [location] turnsSpent) {
	printTurnsSpent(hobopolisTurnsSpent(turnsSpent));
}

void printHobopolisTurnsSpent() {
	printHobopolisTurnsSpent(endGameTurnsSpent());
}


void printSlimetubeTurnsSpent(int [location] turnsSpent) {
	int [location] printTurnsSpent = {$location[The Slime Tube]: turnsSpent[$location[The Slime Tube]]};
	printTurnsSpent(printTurnsSpent);
}

void printSlimetubeTurnsSpent() {
	printSlimetubeTurnsSpent(endGameTurnsSpent());
}


void printEndGameTurnsSpent() {
	int [location] printTurnsSpent = endGameTurnsSpent();
	print("Dreadsylvania:");
	printDreadsylvaniaTurnsSpent(printTurnsSpent);
	print("\nHobopolis:");
	printHobopolisTurnsSpent(printTurnsSpent);
	print("\nSlime Tube:");
	printSlimetubeTurnsSpent(printTurnsSpent);
}


float dreadsylvaniaCompletion(int [location] turnsSpent) {
	return dreadsylvaniaTotalTurnsSpent(turnsSpent).to_float() / kDreadsylvaniaCompleteTurns.to_float();
}

float dreadsylvaniaCompletion() {
	return dreadsylvaniaCompletion(endGameTurnsSpent());
}


float hobopolisCompletion(int [location] turnsSpent) {
	return hobopolisTotalTurnsSpent(turnsSpent).to_float() / kHobopolisCompleteTurns.to_float();
}

float hobopolisCompletion() {
	return hobopolisCompletion(endGameTurnsSpent());
}



// -------------------------------------
// IOTM ITEMS OF THE MONTH
// -------------------------------------

// ensures we have the right familiar before mumming
int smmMummingOption(string buff) {
 switch (buff) {
  case "meat": return 1;
  case "mp": return 2;
  case "mus": case "muscle": return 3;
  case "item": return 4;
  case "myst": return 5;
  case "hp": return 6;
  case "mox": case "moxie": return 7;
 }
 return 0;
}

boolean smmMummingFamiliarHasBuff(string mods,familiar companion) {
 return companion!=$familiar[none] && mods.contains_text("fam("+companion+")");
}

void safeMumming(familiar aFamiliar, string mumBuff) {
	int option=smmMummingOption(mumBuff);
	assert(option>0,"unknown mumming buff: "+mumBuff);
	if (smmMummingFamiliarHasBuff(get_property("_mummeryMods"),aFamiliar)) {
		print(aFamiliar + " already has a mumming trunk buff");
		return;
	}
	if (!have_familiar(aFamiliar) || available_amount($item[mumming trunk])<1) return;
	if ((","+get_property("_mummeryUses")+",").contains_text(","+option+",")) {
		print("Mumming costume "+mumBuff+" was already used; keeping its existing destination.","blue"); return;
	}
	assert(current_round()==0 && !handling_choice(),"mumming requires a clean encounter boundary");
	assert(smmAcquisitionRetrieve(1,$item[mumming trunk]),"unable to retrieve the owned mumming trunk");
	assert(use_familiar(aFamiliar) && my_familiar()==aFamiliar,"unable to switch to "+aFamiliar);
	int turns=total_turns_played(); int adventures=my_adventures(); int cash=my_meat(); int mp=my_mp();
	boolean ok=cli_execute("mummery " + mumBuff);
	assert(ok && smmMummingFamiliarHasBuff(get_property("_mummeryMods"),aFamiliar)
		&& (","+get_property("_mummeryUses")+",").contains_text(","+option+",")
		&& my_familiar()==aFamiliar && current_round()==0 && !handling_choice()
		&& total_turns_played()==turns && my_adventures()==adventures && my_meat()==cash && my_mp()==mp,
		"mumming did not confirm its familiar, costume and free resource receipts");
}


void doseRobortender(item drinkItem) {
	if (!get_property("_roboDrinks").contains_text(drinkItem)) {
		fullAcquire(drinkItem);
		boolean unused = cli_execute("robo " + drinkItem);
	}
}

// default dosing
void doseRobortender() {
	//doseRobortender($item[Newark]);
}


item [phylum] kRobortenderWeakBooze() {
	item [phylum] rval;

	foreach phy, strongBooze in kRobortenderStrongBooze {
		foreach ingred, amt in get_ingredients(strongBooze) {
			if (ingred.to_int() > 9300)
				rval[phy] = ingred;
		}
	}

	return rval;
}

item [phylum] kRobortenderDrops() {
	item [phylum] rval;

	foreach phy, weakBooze in kRobortenderWeakBooze() {
		foreach ingred, amt in get_ingredients(weakBooze) {
			if (ingred.to_int() > 9300)
				rval[phy] = ingred;
		}
	}

	// default booze
	rval[$phylum[beast]] = $item[bottle of gin];
	rval[$phylum[construct]] = $item[bottle of gin];
	rval[$phylum[dude]] = $item[bottle of gin];
	rval[$phylum[undead]] = $item[bottle of gin];

	return rval;
}

// returns the number of robo items dropped so far today
int roboDrops(boolean doPrint) {
	int rval;
	int [item] receipt;
	foreach roboPhylum, roboDrop in kRobortenderDrops() {
		int drops = my_session_items(roboDrop);
		if (drops > 0) {
			receipt[roboDrop] = drops;
			rval += drops;
		}
	}
	if (doPrint)
		printReceipt(receipt);
	return rval;
}

int roboDrops() {
	return roboDrops(true);
}


void printRoboArray(item [phylum] anArray) {
	int i;
	foreach phy, roboItem in anArray {
		print(i++ + ": " + roboItem + " drops from " + phy);
	}
}

void printRoboArray() {
	printRoboArray(kRobortenderDrops());
}


// chance for the next drop
float roboDropChance() {
	int drops = roboDrops(false);
	switch (drops) {
		case 0: return 1.0;

		case 1: case 2: case 3: return 0.5;

		case 4: case 5: case 6: return 0.4;

		case 7: case 8: case 9: return 0.3;

		default: return 0.2;
	}
}


// chance for the next drop at a given location
// including the chance of a NC
float [location] _gRoboDropChanceToLocation;
float roboDropChanceForLocation(location roboLo, boolean doPrint) {
	// cached value
	if (_gRoboDropChanceToLocation contains roboLo)
		return _gRoboDropChanceToLocation[roboLo];

	float baseDropChance = roboDropChance();
	float rval;

	cprint(doPrint, "roboDropChanceForLocation @ " + roboLo + ", with base robo drop chance: " + (baseDropChance * 100) + "%");

	foreach mon, rate in appearance_rates(roboLo) {
		phylum monPhy = monster_phylum(mon);
		float realRate = rate / 100;
		if (kRobortenderDrops() contains monPhy) {
			rval += (realRate * baseDropChance);
		}

		cprint(doPrint, mon + " (" + monPhy + ") appears " + rate + "%", "green");
	}

	cprint(doPrint, "Chance of a robo drop: " + (rval * 100) + "% / turn", "green");

	// cache the value
	_gRoboDropChanceToLocation[roboLo] = rval;
	return rval;
}

float roboDropChanceForLocation(location roboLo) {
	return roboDropChanceForLocation(roboLo, true);
}



// returns the meat value of equipping the robortender for the given monster
int roboEconomicsForMonster(monster roboMo, boolean doPrint) {
	int bestValue = 100;
	float baseDropChance = roboDropChance();
	item [phylum] drops = kRobortenderDrops();
	item [phylum] weak = kRobortenderWeakBooze();
	item [phylum] strong = kRobortenderStrongBooze;
	phylum monPhy = monster_phylum(roboMo);
	if (monPhy == $phylum[none])
		return 0;
	assert(drops contains monPhy, "unknown monster phylum: " + monPhy);

	item bestValueItem = drops[monPhy];
	int bestValuePrice = mall_price(bestValueItem);

	if (mall_price(weak[monPhy]) > bestValuePrice) {
		bestValueItem = weak[monPhy];
		bestValuePrice = mall_price(bestValueItem);
	}
	if (mall_price(strong[monPhy]) > bestValuePrice) {
		bestValueItem = strong[monPhy];
		bestValuePrice = mall_price(bestValueItem);
	}

	bestValue = bestValuePrice * baseDropChance;

	if (doPrint)
		print(roboMo
			+ " drops " + drops[monPhy] + "@" + mall_price(drops[monPhy])
			+ ", weak: " + weak[monPhy] + "@" + mall_price(weak[monPhy])
			+ ", strong: " + strong[monPhy] + "@" + mall_price(strong[monPhy])
			+ " -- best value * robo drop chance: " + bestValue + " meat value per kill"
			, "green");

	return bestValue;
}

int roboEconomicsForMonster(monster roboMo) {
	return roboEconomicsForMonster(roboMo, true);
}



// returns average ROI for the given location
int [location] _gRoboEconomicsToLocation;
int roboEconomicsForLocation(location roboLo, boolean doPrint) {
	// cached value
	if (_gRoboEconomicsToLocation contains roboLo)
		return _gRoboEconomicsToLocation[roboLo];

	float baseDropChance = roboDropChance();
	item [phylum] drops = kRobortenderDrops();
	item [phylum] weak = kRobortenderWeakBooze();
	item [phylum] strong = kRobortenderStrongBooze;
	int totalValue;

	cprint(doPrint, "roboEconomicsForLocation @ " + roboLo + ", with base robo drop chance: " + (baseDropChance * 100) + "%", "green");

	foreach mon, rate in appearance_rates(roboLo) {
		if (mon != $monster[none]) {
			float realRate = max(rate, 0) / 100;
			int roboMoValue = roboEconomicsForMonster(mon, doPrint);
			cprint(doPrint, mon + " @ " + realRate);
			totalValue += roboMoValue * realRate;
		}
	}

	// cache the value
	_gRoboEconomicsToLocation[roboLo] = totalValue;
	return totalValue;
}

int roboEconomicsForLocation(location roboLo) {
	return roboEconomicsForLocation(roboLo, true);
}



// The August Scepter skill for a day of the month. to_skill("Aug. 1") is
// ambiguous (Aug. 1st, 10th to 19th, 31st) and returns none for days 1 to 3,
// so match the full "Aug. <day><suffix>:" name.
skill augustSkill(int day) {
	if (day < 1 || day > 31) return $skill[none];
	matcher name;
	foreach sk in $skills[] {
		name = create_matcher("^Aug\\. " + day + "(st|nd|rd|th):", sk.to_string());
		if (name.find()) return sk;
	}
	return $skill[none];
}

boolean canAugustSkill(int day) {
	boolean augSkillCast = ("_aug" + day + "Cast").get_property().to_boolean();
	int augSkillsCast = "_augSkillsCast".get_property().to_int();
	boolean augTodayCast = "_augTodayCast".get_property().to_boolean();
    int todaysDate = smmGameDate().substring(6).to_int(); // KoL's day, not this computer's
    assert(todaysDate > 0 && todaysDate < 32, "canAugustSkill: didn't get today's date!");

	return (augSkillsCast < 5 && !augSkillCast) || (todaysDate == day && !augTodayCast);
}



boolean freePillKeeperUsed() {
	return "_freePillKeeperUsed".get_property().to_boolean();
}



int luckyValue() {
	return mall_price($item[11-leaf clover]);
}


item nextLuckyToUse() {
	int cost = 0;
	item lowestCostItem;
	int lowestCostItemCost = kMaxInt;

    if (have_item($item[Apriling band saxophone]) && "_aprilBandSaxophoneUses".get_property().to_int() < 3)
        return $item[Apriling band saxophone];

	if (!freePillKeeperUsed())
		return $item[Eight Days a Week Pill Keeper];

	if (canAugustSkill(2))
		return $item[august scepter];

	int speakeasyCost = (3 * 6 * kTurnValue) + 500;
	if (get_property("_speakeasyDrinksDrunk").to_int() < 3 && lowestCostItemCost > speakeasyCost) {
		lowestCostItem = $item[Lucky Lindy];
		lowestCostItemCost = speakeasyCost;
	}

	int pillkeeperCost = 3 * kSpleenValue;
	if (my_spleen_use() <= spleen_limit() - 3 && lowestCostItemCost > pillkeeperCost) {
		lowestCostItem = $item[Eight Days a Week Pill Keeper];
		lowestCostItemCost = pillkeeperCost;
	}

	int cloverCost = mall_price($item[11-leaf clover]);
	if (have_item($item[11-leaf clover]) && lowestCostItemCost > cloverCost) {
		lowestCostItem = $item[11-leaf clover];
		lowestCostItemCost = mall_price($item[11-leaf clover]);
	}

	return lowestCostItem;
}


int nextLuckyCost() {
	item nextLuck = nextLuckyToUse();

	if (nextLuck == $item[Apriling band saxophone])
		return 0;

	if (nextLuck == $item[Eight Days a Week Pill Keeper])
		return (freePillKeeperUsed() ? (3 * kTurnsPerSpleen * kTurnValue) : 0);

	if (nextLuck == $item[august scepter])
		return (canAugustSkill(2) ? 0 : kMaxInt);

	return current_price(nextLuck);
}


// can we get lucky for the given cost
boolean canGetLucky(int cost) {
    return nextLuckyCost() <= cost;
}

// get lucky by whatever means necessary
boolean getLucky() {
	if (have_effect($effect[Lucky!]) > 0)
		return true;

	item nextLuck = nextLuckyToUse();

    if (nextLuck == $item[Apriling band saxophone])
        return cli_execute("apriling lucky");

	if (nextLuck == $item[Eight Days a Week Pill Keeper])
		return cli_execute("pillkeeper lucky");

	if (nextLuck == $item[august scepter])
		return smmRPUseSkill(1, $skill[Aug. 2nd: Find an Eleven-Leaf Clover Day]);

	if (nextLuck != $item[11-leaf clover])
		abort("unknown lucky-getting mechanism");

	fullAcquire($item[11-leaf clover]);
	return museumSafeUse(1, $item[11-leaf clover]);
}



int [location] luckyAdventuresByMeatGainMap() {
	return int [location] {
		$location[Camp Logging Camp] : historical_price($item[poutine]) + historical_price($item[balaclava baklava]) + historical_price($item[blatantly canadian]),
		$location[The Poker Room] : 300, // 20 mox
		$location[The Roulette Tables] : 320, // 20 mys
		$location[The Copperhead Club] : historical_price($item[Flamin' Whatshisname]) * 3,
		$location[The Haunted Ballroom] : 0, // 2xmainstat mox
		$location[The Haunted Bathroom] : 0, // 2xmainstat mys
		$location[The Haunted Billiards Room] : historical_price($item[cube of billiard chalk]),
		$location[The Haunted Conservatory] : historical_price($item[pile of dusty animal bones]),
		$location[The Haunted Gallery] : 0, // 2xmainstat mus
		$location[The Haunted Kitchen] : historical_price($item[freezerburned ice cube]),
		$location[The Haunted Library] : historical_price($item[black eyedrops]),
		$location[The Haunted Pantry] : historical_price($item[tasty tart]) * 3,
		$location[The Haunted Storage Room] : 1000, // 1 PVP-able item that you're wearing
		$location[Outskirts of Camp Logging Camp] : historical_price($item[forest tears]) * 3,
		$location[The Haunted Boiler Room] : historical_price($item[Bram's choker]),
		$location[The Sleazy Back Alley] : historical_price($item[distilled fortified wine]) * 3,
		$location[The Limerick Dungeon] : historical_price($item[cyclops eyedrops]),
		$location[Itznotyerzitz Mine] : historical_price($item[asbestos ore]), // could be any ore, assume they're all the same price
		$location[The Goatlet] : historical_price($item[can of spinach]),
		$location[Lair of the Ninja Snowmen] : historical_price($item[bottle of antifreeze]),
		$location[The Icy Peak] : historical_price($item[frozen Mob Penguin]),
		$location[The Smut Orc Logging Camp] : 0, // 3xglue, 3xplank (all quest items)
		$location[A-boo Peak] : historical_price($item[death blossom]), // +2 a-boo clues (quest items)
		$location[Twin Peak] : 0, // 10 turns of Your Interest is Peaked
		$location[Oil Peak] : historical_price($item[bubblin' crude]) * 3 + historical_price($item[unnatural gas]),
		$location[A Mob of Zeppelin Protesters] : 0, // NC for Zep quest
		$location[The Red Zeppelin] : historical_price($item[red foxglove]) + 0.01 * historical_price($item[Red Fox glove]),
		$location[The Valley of Rof L'm Fao] : historical_price($item[ASCII shirt]) + historical_price($item[30669 scroll]) + historical_price($item[33398 scroll]) + historical_price($item[334]) * 2,
		$location[The Outskirts of Cobb's Knob] : historical_price($item[Knob Goblin lunchbox]),
		$location[Cobb's Knob Barracks] : historical_price($item[Knob Goblin elite helm]) + historical_price($item[Knob Goblin elite pants]) + historical_price($item[Knob Goblin elite polearm]),
		$location[Cobb's Knob Kitchens] : historical_price($item[Knob Kitchen grab-bag]),
		$location[Cobb's Knob Harem] : historical_price($item[scented massage oil]) * 3,
		$location[Cobb's Knob Treasury] : historical_price($item[Knob Goblin visor ]) * 0.5 + 2 * 100 + 1000,
		$location[The Knob Shaft] : historical_price($item[bubblewrap ore]) * 3, // or cardboard, or styrofoam
		$location[Cobb's Knob Laboratory] : historical_price($item[bottle of Mystic Shell]),
		$location[Cobb's Knob Menagerie\, Level 2] : historical_price($item[irradiated pet snacks]),
		$location[The Spooky Gravy Burrow] : historical_price($item[spooky lipstick]),
		$location[Post-Quest Bugbear Pens] : historical_price($item[bugbear beanie]) + historical_price($item[bugbear bungguard]),
		$location[Tower Ruins] : historical_price($item[disembodied brain]), // 15 mys
		$location[The "Fun" House] : historical_price($item[box]) * 3,
		$location[The Cola Wars Battlefield] : historical_price($item[six-pack of New Cloaca-Cola]),
		$location[Cola Wars Battlefield (Cloaca Uniform)] : historical_price($item[six-pack of New Cloaca-Cola]),
		$location[Cola Wars Battlefield (Dyspepsi Uniform)] : historical_price($item[six-pack of New Cloaca-Cola]),
		$location[The Unquiet Garves] : historical_price($item[poltergeist-in-the-jar-o]),
		$location[The VERY Unquiet Garves] : historical_price($item[disembodied brain]) + historical_price($item[smart skull]),
		$location[Guano Junction] : historical_price($item[Eau de Guaneau]),
		$location[The Batrat and Ratbat Burrow] : historical_price($item[Dogsgotnonoz pills]),
		$location[The Castle in the Clouds in the Sky (Basement)] : 0, // NAGAMAR quest items
		$location[The Castle in the Clouds in the Sky (Ground Floor)] : historical_price($item[possibility potion]),
		$location[The Castle in the Clouds in the Sky (Top Floor)] : historical_price($item[Mick's IcyVapoHotness Inhaler]),
		$location[The Spectral Pickle Factory] : historical_price($item[spectral pickle]), // not normally available
		$location[The Spooky Forest] : max(historical_price($item[bowl of lucky charms]), historical_price($item[leprechaun hatchling]) * 0.5),
		$location[Whitey's Grove] : historical_price($item[bag of lard]),
		$location[The Black Forest] : historical_price($item[black picnic basket]),
		$location[The Dark Elbow of the Woods] : historical_price($item[SPF 451 lip balm]),
		$location[The Dark Heart of the Woods] : historical_price($item[SPF 451 lip balm]),
		$location[The Dark Neck of the Woods] : historical_price($item[SPF 451 lip balm]),
		$location[Pandamonium Slums] : historical_price($item[SPF 451 lip balm]),
		$location[The Hidden Park] : historical_price($item[shrinking powder]),
		$location[The Hidden Temple] : historical_price($item[stone wool]) * 3,
		$location[8-Bit Realm] : historical_price($item[[2426]fire flower]),
		$location[Thugnderdome] : historical_price($item[Gnomish toolbox]),
		$location[South of the Border] : historical_price($item[donkey flipbook]),
		$location[The Oasis] : 0, // 20 turns of Ultrahydrated
		$location[The Orcish Frat House] : historical_price($item[bottle of rhinoceros hormones]),
		$location[The Orcish Frat House (In Disguise)] : historical_price($item[roll of drink tickets]),
		$location[The Hippy Camp] : historical_price($item[teeny-tiny magic scroll]),
		$location[The Hippy Camp (In Disguise)] : historical_price($item[fruit basket]),
		$location[The Obligatory Pirate's Cove] : historical_price($item[bottle of pirate juice]),
		$location[A Maze of Sewer Tunnels] : 0, // clan trophy
		$location[Burnbarrel Blvd.] : historical_price($item[jar of squeeze]) - 5 * kTurnValue, // costs 5 hobo coins, which are untradeable
		$location[Exposure Esplanade] : historical_price($item[bowl of fishysoisse]) - 5 * kTurnValue, // costs 5 hobo coins, which are untradeable
		$location[The Heap] : historical_price($item[concentrated garbage juice]) - 5 * kTurnValue, // costs 5 hobo coins, which are untradeable
		$location[The Ancient Hobo Burial Ground] : historical_price($item[deadly lampshade]) - 5 * kTurnValue, // costs 5 hobo coins, which are untradeable
		$location[The Purple Light District] : historical_price($item[lewd playing card]) - 5 * kTurnValue, // costs 5 hobo coins, which are untradeable
		$location[The Briny Deeps] : historical_price($item[beefy fish meat]) * 2 + historical_price($item[glistening fish meat]) * 2 + historical_price($item[slick fish meat]) * 2,
		$location[The Brinier Deepers] : 50 * 1000, // 50 adv of Fishy
		$location[An Octopus's Garden] : historical_price($item[giant pearl]),
		$location[The Wreck of the Edgar Fitzsimmons] : historical_price($item[long-forgotten necklace]),
		$location[The Dive Bar] : historical_price($item[shavin' razor]),
		$location[Madness Reef] : 20 * 500, // 20 adv of +100 item (underwater only)
		$location[The Mer-Kin Outpost] : historical_price($item[sand dollar]) * 17.5,
		$location[The Primordial Soup] : historical_price($item[memory of some delicious amino acids]) * 3.5 + historical_price($item[memory of a CA base pair]) * 0.5 + historical_price($item[memory of a CT base pair]) * 0.5 + historical_price($item[memory of a GT base pair]) * 0.5 + historical_price($item[memory of an AG base pair]) * 0.5 + historical_price($item[memory of an AT base pair]) * 0.5 + historical_price($item[memory of a CA base pair]) * 0.5,
		$location[Ye Olde Medievale Villagee] : historical_price($item[straw]) + historical_price($item[leather]) + historical_price($item[clay]),
		$location[Vanya's Castle Chapel] : historical_price($item[pixel stopwatch]),
		$location[Art Class] : historical_price($item[twisted piece of wire]) + historical_price($item[angry inch]) + historical_price($item[eraser nubbin]) + historical_price($item[lump of clay]),
		$location[Chemistry Class] : historical_price($item[chlorine crystal]) + historical_price($item[ph balancer]) + historical_price($item[mysterious chemical residue]) + historical_price($item[nugget of sodium]),
		$location[Shop Class] : historical_price($item[jigsaw blade]) + historical_price($item[wood screw]) + historical_price($item[balsa plank]) + historical_price($item[blob of wood glue]),
		$location[The Hallowed Halls] : historical_price($item[folder (KOLHS)]),
	};
}

// Guaranteed simple item rewards shared by the daily route and redirects.
// The larger historical economics table includes conditional outcomes and
// quest utilities, so it is not an automatic destination whitelist.
item [location] smmLuckyPrizes() {
 return item [location] {
  $location[The Hidden Temple]:$item[stone wool],
  $location[The Black Forest]:$item[black picnic basket],
  $location[The Unquiet Garves]:$item[poltergeist-in-the-jar-o],
  $location[The Batrat and Ratbat Burrow]:$item[Dogsgotnonoz pills]
 };
}

int smmLuckyQuantity(location zone) { return zone==$location[The Hidden Temple] ? 3 : ((smmLuckyPrizes() contains zone) ? 1 : 0); }

location smmLuckyPick(float [location] values,boolean [location] reachable,location requested,boolean hydrated) {
 if (requested==$location[The Oasis] && !hydrated && reachable[requested]) return requested;
 location best=reachable[$location[The Oasis]] ? $location[The Oasis] : $location[none];
 float gain;
 foreach zone, prize in smmLuckyPrizes() if (reachable[zone] && values[zone]>gain) { best=zone; gain=values[zone]; }
 return best;
}


location [] luckyEconomics(boolean shouldPrint) {
	int [location] luckyAdventuresByMeatGainMap = luckyAdventuresByMeatGainMap();
	location [int] sortableLucky;
	int idx;
	foreach aloc, meatGain in luckyAdventuresByMeatGainMap {
		sortableLucky[idx++] = aloc;
	}
	sort sortableLucky by -luckyAdventuresByMeatGainMap[value];

	if (shouldPrint)
		foreach ind, aloc in sortableLucky
			print(aloc + ": " + luckyAdventuresByMeatGainMap[aloc]);

	return sortableLucky;
}

location [] luckyEconomics() {
	return luckyEconomics(true);
}



// returns meat gain info at CURRENT bonus drop for owned copies or reachable fights
// only returns monsters with values over a threshold (currently kTurnValue) OR with pp-only items
// #pickpocketEconomics #pickpocket economics #ppEconomics #pp economics
int [monster] pickpocketonomics(boolean doPrint, boolean [monster] reachable) {
	int [monster] rval;
	monster [int] allMons;
	int idx;
	foreach amon in $monsters[] {
		allMons[idx++] = amon;
	}

	sort allMons by -monsterPPMeatValue(value, numeric_modifier("Pickpocket Chance"), false);

	cprint(doPrint, "value of picketpocketing this monster:");
	foreach i, amon in allMons {
		boolean hasPPOnly = hasPPOnly(amon);
		int ppVal = monsterPPMeatValue(amon, numeric_modifier("Pickpocket Chance"), false);
		if ((isCopyable(amon) || reachable[amon]) && (ppVal > kTurnValue || hasPPOnly)) {
			cprint(doPrint && ppVal > 0, amon + " @ "  + ppVal, hasPPOnly ? "green" : "");
			//cprint(doPrint, amon + " @ "  + ppVal, hasPPOnly ? (isCopyable ? "green" : "orange") : (isCopyable ? "" : "red")); // printing non-copyable monsters makes the list too long
			rval[amon] = ppVal;
		}
	}

	return rval;
}

// Check access only for zones containing a relevant non-copyable target.
// can_adventure may refresh quest state; this report never prepares access,
// consumes an unlock item or starts an adventure.
boolean [monster] reachablePickpocketTargets() {
	boolean [monster] candidates;
	boolean [monster] reachable;
	foreach foe in $monsters[]
		if (!isCopyable(foe) && (hasPPOnly(foe) || monsterPPMeatValue(foe,numeric_modifier("Pickpocket Chance"),false)>kTurnValue)) candidates[foe]=true;
	foreach zone in $locations[] {
		boolean relevant;
		float [monster] appearances=appearance_rates(zone);
		foreach foe, rate in appearances
			if (rate>0 && candidates[foe]) relevant=true;
		if (!relevant || !can_adventure(zone)) continue;
		foreach foe, rate in appearances
			if (rate>0 && candidates[foe]) reachable[foe]=true;
	}
	return reachable;
}

int [monster] pickpocketonomics(boolean doPrint) {
	return pickpocketonomics(doPrint,reachablePickpocketTargets());
}

int [monster] pickpocketonomics() {
	return pickpocketonomics(true);
}


// #hug pocket
int [monster] hugpocketenomics(boolean doPrint) {
	int [monster] rval;
	monster [int] allMons;
	int idx;
	foreach amon in $monsters[] {
		allMons[idx++] = amon;
	}

	sort allMons by -monsterHugpocketMeatValue(value, false);

	cprint(doPrint, "value of hugpocketenomics this monster:");
	foreach i, amon in allMons {
		if (isCopyable(amon)) {
			int ppVal = monsterHugpocketMeatValue(amon, false);
			cprint(doPrint && ppVal > 0, amon + " @ "  + ppVal, hasPPOnly(amon) ? "green" : "");
			rval[amon] = ppVal;
		}
	}

	return rval;
}

int [monster] hugpocketenomics() {
	return hugpocketenomics(true);
}


int familiarMeatValue(familiar afam, item famEq, monster amon, boolean conditionalDrops) {
	int famItemBonus = numeric_modifier(afam, "Item Drop", familiarWeight(afam), famEq);
	int famMeatBonus = numeric_modifier(afam, "Meat Drop", familiarWeight(afam), famEq);

	return amon.monsterTotalMeatValue(conditionalDrops, famItemBonus, famMeatBonus) - amon.monsterBaseTotalMeatValue(conditionalDrops);
}


// returns the meat gain for the given monster
// includes: +item/+meat familiars, robortender
int [familiar, item] familiarMeatValue(monster amon, boolean conditionalDrops, boolean doPrint) {
	int [familiar, item] rval;

	rval[$familiar[Robortender], $item[toggle switch (Bartend)]] = familiarMeatValue($familiar[Robortender], $item[toggle switch (Bartend)], amon, conditionalDrops) + roboEconomicsForMonster(amon, false);
	rval[$familiar[Trick-or-Treating Tot], $item[li'l ninja costume]] = familiarMeatValue($familiar[Trick-or-Treating Tot], $item[li'l ninja costume], amon, conditionalDrops);
	rval[$familiar[Trick-or-Treating Tot], $item[li'l pirate costume]] = familiarMeatValue($familiar[Trick-or-Treating Tot], $item[li'l pirate costume], amon, conditionalDrops);
	rval[$familiar[Cat Burglar], $item[burglar/sleep mask]] = familiarMeatValue($familiar[Cat Burglar], $item[burglar/sleep mask], amon, conditionalDrops);
	rval[$familiar[XO Skeleton], $item[exo-xo-skeleton-skeleton]] = familiarMeatValue($familiar[XO Skeleton], $item[exo-xo-skeleton-skeleton], amon, conditionalDrops);
	rval[$familiar[Hobo Monkey], $item[tiny bindle]] = familiarMeatValue($familiar[Hobo Monkey], $item[tiny bindle], amon, conditionalDrops);

	if (doPrint)
		foreach afam, it, meatVal in rval
			print(afam + " wearing " + it + " adds " + meatVal + " value");

	return rval;
}

int [familiar, item] familiarMeatValue(monster amon, boolean conditionalDrops) {
	return familiarMeatValue(amon, conditionalDrops, true);
}



int effectiveGingerbreadCityTurns() {
	int base = to_int(get_property("_gingerbreadCityTurns"));
	int clockAdvance = 0;
	if (to_boolean(get_property("_gingerbreadClockAdvanced"))) clockAdvance = 5;
	return base + clockAdvance;
}


int [int, string] gingerbreadLeaderboard() {
	string page = visit_url("/place.php?whichplace=gingerbreadcity&action=gc_leaderboard", false);
	matcher leaderboardMatcher = create_matcher("<tr><td><b><a class=nounder href=showplayer.php\\?who=[0-9]+>(.+?)</a></b></td><td></td><td>([0-9,]+) sprinkles</td></tr>", page);
	int [int, string] rval;
	int i = 1; // first place is 1
	while (find(leaderboardMatcher)) {
		string leaderName = group(leaderboardMatcher, 1);
		int leaderAmount = to_int(group(leaderboardMatcher, 2));
        rval[i++, leaderName] = leaderAmount;
	}

    assert(isValidTop10List(rval), "didn't get a valid gingerbread leaderboard");
    return rval;
}

void printGingerbreadLeaderboard() {
    int [int, string] leaderboard = gingerbreadLeaderboard();
    printTop10List(leaderboard);
}



int [monster] parseFantasyRealmMonstersKilled() {
	int [monster] rval;
	string [int, int] parser = group_string(get_property("_frMonstersKilled"), ",?([^:]+):(\\d+)");
	foreach i in parser {
		monster aMonster = to_monster(parser[i][1]);
		int aKillCount = to_int(parser[i][2]);
		rval[aMonster] = aKillCount;
		//print("found monster: " + aMonster + ", killed: " + aKillCount);
	}
	return rval;
}



// map location to monster for fantasy realm zones (or any zone with 1 monster really)
monster zoneMonster(location aloc) {
	float [monster] zonemons = appearance_rates(aloc);
	foreach amon, rate in zonemons
		if (rate > 0)
			return amon;
	assert(false, "all FR zones should have a monster!");
	return $monster[none];
}



boolean frAreaAvailable(location zone,string unlocked) {
	foreach i, name in split_string(unlocked,",")
		if (name!="" && name.to_location()==zone) return true;
	return false;
}

// Five kills alone leave the final choice outstanding. Mafia removes the
// area only when that choice is submitted. Both facts are needed for a skip.
boolean frZoneFinished(location zone,string unlocked,int [monster] killed) {
	if (zone==$location[none] || frAreaAvailable(zone,unlocked)) return false;
	monster [int] foes=get_monsters(zone);
	if (count(foes)==0) return false;
	foreach i, foe in foes if (foe==$monster[none] || killed[foe]<5) return false;
	return true;
}

boolean frZoneFinished(location zone) {
	return frZoneFinished(zone,get_property("_frAreasUnlocked"),parseFantasyRealmMonstersKilled());
}

int frHoursNeeded(string [] locStrings,string unlocked,int [monster] killed) {
	int hoursNeeded;
	boolean needsCrossroads;
	boolean [location] seen;
	foreach idx, name in locStrings {
		location zone=name.to_location();
		assert(zone!=$location[none],"FantasyRealm: unknown route area "+name);
		if ((seen contains zone) || frZoneFinished(zone,unlocked,killed)) continue;
		seen[zone]=true;
		hoursNeeded+=1;
		if (($locations[The Towering Mountains,The Mystic Wood,The Putrid Swamp,The Cursed Village,The Sprawling Cemetery] contains zone)
			&& !frAreaAvailable(zone,unlocked)) needsCrossroads=true;
	}
	if (needsCrossroads && frAreaAvailable($location[The Bandit Crossroads],unlocked)
		&& !(seen contains $location[The Bandit Crossroads])) hoursNeeded+=1;
	return hoursNeeded;
}

int frHoursNeeded(string [] locStrings) {
	return frHoursNeeded(locStrings,get_property("_frAreasUnlocked"),parseFantasyRealmMonstersKilled());
}

void frEnsureHoursNeeded(string [] locStrings) {
	int hoursLeft = get_property("_frHoursLeft") == "" ? 5 : get_property("_frHoursLeft").to_int();
	int needed=frHoursNeeded(locStrings);
	assert(hoursLeft>=needed,"FantasyRealm: need "+needed+" HOURS for the remaining route, have "+hoursLeft);
}


// if a location is unlocked, add 5 - number of zone monsters killed
// if a location is not unlocked, add 5 for the locked zone, plus 5 for the (unknown) zone that unlocks it
void frEnsureTurnsNeeded(string [] locStrings) {
	assert(my_adventures() >= (frHoursNeeded(locStrings) * 6) + 1, "FantasyRealm: not enough TURNS left");
}



// uses the briefcase to get anEffect until anEffect has minimumNumberOfTurns
boolean briefcase_if_needed(effect anEffect, int minimumNumberOfTurns) {
	if (true) return true; // briefcase use is switched off; the code below is kept for when it is switched back on

	string [effect] BriefcaseEffectsMap = {
		$effect[A View to Some Meat] : "meat",
		$effect[Items Are Forever] : "item",
		$effect[Initiative and Let Die] : "init"
	};

	int clicksUsed = to_int(get_property("_kgbClicksUsed"));
	boolean executed = false;
	while (have_effect(anEffect) < minimumNumberOfTurns && clicksUsed < 22) {
		executed = cli_execute("briefcase buff " + BriefcaseEffectsMap[anEffect]);
		clicksUsed = to_int(get_property("_kgbClicksUsed"));
		if (!executed) return false;
	}
	return true;

	return cli_execute_if_needed("briefcase buff " + BriefcaseEffectsMap[anEffect], anEffect, minimumNumberOfTurns);
}



// returns true if any Asdon Martin buff is current on
boolean drivingAsdonMartin() {
	effect [] AsdonMartinEffects = {
		$effect[Driving Obnoxiously],
		$effect[Driving Stealthily],
		$effect[Driving Wastefully],
		$effect[Driving Safely],
		$effect[Driving Recklessly],
		$effect[Driving Intimidatingly],
		$effect[Driving Quickly],
		$effect[Driving Observantly],
		$effect[Driving Waterproofly]
	};
	foreach index in AsdonMartinEffects
		if (have_effect(AsdonMartinEffects[index]) > 0)
			return true;
	return false;
}


// returns true if we have no asdon marten effect or we have the given effect
boolean drivingAsdonMartin(effect asdonEffect) {
	return have_effect(asdonEffect) > 0 || !drivingAsdonMartin();
}



// returns all possible asdon martin fuel sorted by best meat efficiency
item [] asdonFuel() {
	int expensiveValue = 100;
	item [int] inv_items = inventoryArray();

	// filter for fuel items
	item [int] fuelItems;
	int fuelIndex;
	foreach idx, it in inv_items {
		if ((item_type(it) == "food" || item_type(it) == "booze")
			&& (it.fullness > 0 || it.inebriety > 0)
			&& (count(get_ingredients(it)) > 0)
			&& is_pvpable(it))
			fuelItems[fuelIndex++] = it;
	}

	// filter for price
	item [int] filteredItems;
	int filteredIndex;
	foreach idx, it in fuelItems {
		int nutrition = nutrition(it); // number of adventures
		if (nutrition>0 && historical_price(it)>0 && historical_price(it) / nutrition < expensiveValue)
			filteredItems[filteredIndex++] = it;
	}

	// sort by cost per adventure gained
	sort filteredItems by historical_price(value) / nutrition(value);

	return filteredItems;
}


void printAsdonMartFuel() {
	item [int] filteredItems = asdonFuel();
	foreach idx, it in filteredItems {
		int nutrition = nutrition(it); // number of adventures
		print(item_amount(it) + "x " + it + " (" + nutrition + " adv @ " + (historical_price(it) / nutrition) + " meat/adv)");
	}
}


item bestAsdonFuel() {
	return asdonFuel()[0];
}


// uses generic food to fuel the asdon martin
void fuelAsdonMartin(int moreFuel) {
	assert(isAsdonWorkshed(), "fuelAsdonMartin: no Asdon Martin in your workshed!");

	int goalFuel = get_fuel() + moreFuel;
	int neededFuel = moreFuel;

	while (neededFuel > 0) {
		item bestFuel = bestAsdonFuel();
		int amtFuelToAcquire = ceil(neededFuel.to_float() / nutrition(bestFuel).to_float());
		print("fuelAsdonMartin: have " + get_fuel() + " need " + goalFuel + ". Fuelling with: " + amtFuelToAcquire + " x " + bestFuel, "green");

		int amtFuelBought;
		int amtFuelToUse;
		int tries = 3;
		while (amtFuelToUse == 0 && tries > 0) {
			amtFuelBought = smmAcquisitionBuy(amtFuelToAcquire,bestFuel,bestFuel.historical_price() * 1.05);
			amtFuelToUse = min(amtFuelBought, item_amount(bestFuel));
			// Preserve the purchased item's identity through the receipt and
			// fuel request. Repricing must not substitute another stack.
			if (amtFuelToUse==0) {
				bestFuel = bestAsdonFuel();
				amtFuelToAcquire = ceil(neededFuel.to_float() / nutrition(bestFuel));
			}
			tries--;
		}
		assert(amtFuelToUse > 0, "fuelAsdonMartin: we should have fuel at this point");
		if (!smmMuseumMaySpend(bestFuel,amtFuelToUse)) abort("Asdon fuel would consume protected Museum stock; hold the purchase for review.");
		int beforeFuel=get_fuel();
		if (!cli_execute("asdonmartin fuel " + amtFuelToUse + " " + bestFuel) || get_fuel()<=beforeFuel)
			abort("Asdon fuel request made no progress; stopped without retrying purchases.");

		neededFuel = goalFuel - get_fuel();
		bestFuel = bestAsdonFuel();
		amtFuelToAcquire = ceil(neededFuel / nutrition(bestFuel));
	}
}


int costOfAsdonMartinFuel(int fuelLevel) {
	if (fuelLevel<=0) return 0;
	item bestFuel = bestAsdonFuel();
	if (bestFuel==$item[none] || nutrition(bestFuel)<=0) return kMaxInt;
	int amtFuelToAcquire = ceil(fuelLevel.to_float() / nutrition(bestFuel).to_float());
	return historical_price(bestFuel) * amtFuelToAcquire;
}

int costOfAsdonMartinBuff() {
	return costOfAsdonMartinFuel(37);
}


// ensure the Asdon Martin is fueled up to fuelLevel
// False, with nothing bought, fuelled or aborted, while the Asdon is a scheduled
// workshed visitor (the one guard for every automatic refuel, #123).
boolean ensureAsdonMartinFuel(int fuelLevel) {
	assert(isAsdonWorkshed(), "ensureAsdonMartinFuel: no Asdon Martin in your workshed!");

	if (asdonAutomationHeld()) {
		print("ensureAsdonMartinFuel: the Asdon is a scheduled workshed visitor; no automatic fuel.", "orange");
		return false;
	}
	int moreFuel = fuelLevel - get_fuel();
	if (moreFuel > 0)
		fuelAsdonMartin(moreFuel);
	return true;
}


// use the asdonmartin, fueling enough for the buff if we're not in ronin
boolean unfueled_asdonmartin(string style, int times) {
	assert(isAsdonWorkshed(), "unfueled_asdonmartin: no Asdon Martin in your workshed!");
	if (asdonAutomationHeld()) return false; // a scheduled workshed visitor is not driven (#123)

	print("buffing asdon martin " + style + ", " + times + " times", "blue");
	for i from 1 to times {
		if (!cli_execute("asdonmartin drive " + style))
			return false;
	}

	return true;
}


boolean multi_asdonmartin(string style, int times) {
	assert(isAsdonWorkshed(), "fueled_asdonmartin: no Asdon Martin in your workshed!");
	if (asdonAutomationHeld()) return false; // a scheduled workshed visitor is not driven (#123)
	ensureAsdonMartinFuel(times * 37);
	return unfueled_asdonmartin(style, times);
}


// use the asdonmartin, fueling enough for the buff if we're not in ronin
boolean fueled_asdonmartin(string style, int minimumNumberOfTurns) {
	assert(isAsdonWorkshed(), "fueled_asdonmartin: no Asdon Martin in your workshed!");
	if (asdonAutomationHeld()) return false; // a scheduled workshed visitor is not driven (#123)

	// inv elven hardtack; inv elven squeeze; inv unidentified jerky; inv white lightning; inv handful of nuts and berries;
	// fill up enough to handle the uses we're about to do
	int effect_turns = have_effect(to_effect("Driving " + style));
	int neededTurns = minimumNumberOfTurns - effect_turns;
	int toDrive = ceil(neededTurns / 30.0) + 1;

	if (neededTurns > 0)
		ensureAsdonMartinFuel(toDrive * 37);

	print("buffing " + toDrive + " times, total fuel required: " + (toDrive * 37) + " to get: " + minimumNumberOfTurns + " turns of style: " + style + " effect turns: " + effect_turns + " needed turns: " + neededTurns);
	return cli_execute_if_needed("asdonmartin drive " + style, to_effect("Driving " + style), minimumNumberOfTurns);
}


// does a fueledAsdonMartin() only if we aren't already driving some other buff
void safeFueledAsdonMartin(effect desiredEffect, int minTurns) {
	assert(isAsdonWorkshed(), "safeFueledAsdonMartin: no Asdon Martin in your workshed!");
	if (asdonAutomationHeld()) return; // a scheduled workshed visitor is not driven (#123)

	foreach idx, aDriveEffect in kDrivingStyles {
		if (aDriveEffect != desiredEffect && have_effect(aDriveEffect) > 0)
			return;
	}

	// fill up enough to handle the uses we're about to do
	int effect_turns = have_effect(desiredEffect);
	int neededTurns = minTurns - effect_turns;
	if (neededTurns > 0) {
		int toDrive = ceil(neededTurns / 30.0) + 1;
		ensureAsdonMartinFuel(toDrive * 37);
		print("buffing " + toDrive + " times, total fuel required: " + (toDrive * 37) + " to get: " + minTurns + " turns of style: " + desiredEffect + " effect turns: " + effect_turns + " needed turns: " + neededTurns);
	}

	cli_execute_if_needed("asdonmartin drive " + substring(desiredEffect, 8), desiredEffect, minTurns);
}



// return the current debuff that the micrometerorite skill does
float micrometerorite_percent() {
	return max(0.10, 0.25 - (get_property("_micrometeoriteUses").to_float() / 100.0));
}



// returns the location to find the given latte lovers member's mug ingredient
location latteGrindLocationForIngredient(string ingredient) {
	return kLatteLocations[ingredient];
}


// returns the latte lovers member's mug ingredient we might find at the given location (note that it might already be unlocked!)
string latteIngredientForLocation(location aLocation) {
	foreach ingredient, latteLocation in kLatteLocations {
		if (latteLocation == aLocation)
			return ingredient;
	}
	return "";
}


boolean isLatteIngredientUnlocked(string ingredient) {
	return get_property("latteUnlocks").contains_text(ingredient);
}


// returns true if we have the latte lovers member's mug ingredient that is unlocked by adventuring at aLocation
boolean isLatteLocationUnlocked(location aLocation) {
	return isLatteIngredientUnlocked(latteIngredientForLocation(aLocation));
}


record SmmLatteState {
	int left;            // refills KoL still allows today
	int free;            // those not held by another planner owner
	boolean banishReady; // Throw Latte on Opponent is unused since the last refill
};
boolean smmLatteTestMode;
SmmLatteState smmLatteTestState;
string smmLatteTestAction;

// Another owner's hold is the only thing that makes free differ from left.
SmmLatteState smmLatteState(int left, boolean banishReady, string owner, SmmRPResource [string] resources, SmmRPReservation [int] holds) {
	SmmLatteState state = new SmmLatteState(left, left, banishReady);
	if (smmRPReservedForOthers("latte.refills", owner, holds) > 0)
		state.free = min(left, smmRPSpendable("latte.refills", owner, resources, holds));
	return state;
}

SmmLatteState smmLatteState() {
	if (smmLatteTestMode) return smmLatteTestState;
	string owner = smmRPOwner();
	SmmRPReservation [int] holds = smmRPReservations();
	return smmLatteState(3 - to_int(get_property("_latteRefillsUsed")), !to_boolean(get_property("_latteBanishUsed")),
		owner, smmRPResourcesForHolds(owner, holds), holds);
}

boolean smmLatteRefill(string command) {
	if (!smmLatteTestMode) return cli_execute(command);
	if (smmLatteTestAction == "") abort("Latte refill fixture requires an action callback");
	string action = smmLatteTestAction;
	return call boolean action(command);
}

// ease-of-use helper function for refilling latte lovers member's mug automatically
// never spends a refill another planner owner holds
boolean refillLatteIfRequired(string ing1, string ing2, string ing3) {
	SmmLatteState latte = smmLatteState();
	if (!latte.banishReady && latte.free > 0)
		return smmLatteRefill("latte refill " + ing1 + " " + ing2 + " " + ing3);
	return latte.banishReady;
}

// refills the latte lovers member's mug if required with priority ingredients (+item, +meat, +fam OR +adv)
// will refill with random default ingredients (+exp/+stats) if any of the priority items are not unlocked
// returns true if the latte is filled
boolean refillLatteIfRequired() {
	boolean cajunUnlocked = isLatteIngredientUnlocked("cajun");
	boolean carrotUnlocked = isLatteIngredientUnlocked("carrot");
	boolean rawhideUnlocked = isLatteIngredientUnlocked("rawhide");
	boolean guarnaUnlocked = isLatteIngredientUnlocked("guarna");

	SmmLatteState latte = smmLatteState();
	if (!latte.banishReady && latte.free > 0) {
		string ing1 = cajunUnlocked ? "cajun" : "cinnamon"; // +meat or mox
		string ing2 = carrotUnlocked ? "carrot" : "pumpkin"; // +item or mys
		string ing3 = rawhideUnlocked ? "rawhide" : "vanilla"; // +fam or mus
		if (latte.left == 1)
			ing3 = guarnaUnlocked ? "guarna" : "vanilla"; // +adv or mus
		return refillLatteIfRequired(ing1, ing2, ing3);
	}
	return latte.banishReady;
}



boolean onGuzzlrQuest() {
	if (get_property("questGuzzlr") == "unstarted")
		return false;
	return true;
}


// returns the number of combats at the Guzzlr quest location that will complete the quest
int guzzlrQuestTurns(boolean withShoes) {
	assert(onGuzzlrQuest(), "guzzlrQuestTurns: we're not on a Guzzlr quest!");
    int guzzlrQuestProgressLeft = 100 - get_property("guzzlrDeliveryProgress").to_int();
    float guzzlrQuestIncrement = max(3, 10 - get_property("_guzzlrDeliveries").to_int());
    float guzzlrQuestShoedIncrement = floor(1.5 * guzzlrQuestIncrement);
    int guzzlrQuestFightsLeft = ceil(guzzlrQuestProgressLeft / guzzlrQuestIncrement);
    int guzzlrQuestShoedFightsLeft = ceil(guzzlrQuestProgressLeft / guzzlrQuestShoedIncrement);

	if (withShoes)
		return guzzlrQuestShoedFightsLeft;
	else
		return guzzlrQuestFightsLeft;
}


void printGuzzlrQuest() {
	if (get_property("questGuzzlr") == "unstarted")
		print("No Guzzlr quest started!", "green");
	else
		print(get_property("guzzlrQuestTier") + " tier quest: go to " + get_property("guzzlrQuestLocation") + " and give a " + get_property("guzzlrQuestBooze"), "green");
	print("abandoned a quest: " + get_property("_guzzlrQuestAbandoned") + ", today's deliveries plat: " + get_property("_guzzlrPlatinumDeliveries") + ", gold: " + get_property("_guzzlrGoldDeliveries") + ", total deliveries today: " + get_property("_guzzlrDeliveries"), "green");
}


// choiceOption = 2 for bronze, 3 for gold, 4 for platinum
// returns true if we're on the selected tier of quest, whether we had to get a new quest or we're on it already
boolean getGuzzlrQuest(int choiceOption) {
	if (onGuzzlrQuest()) {
		print(get_property("guzzlrQuestTier") + " Guzzlr quest already started!", "red");
		printGuzzlrQuest();
		return choiceOption == 4 ? get_property("guzzlrQuestTier") == "platinum" : choiceOption == 3 ? get_property("guzzlrQuestTier") == "gold" : get_property("guzzlrQuestTier") == "bronze";
	}
	if (choiceOption == 3) { // gold
		if (to_int(get_property("_guzzlrGoldDeliveries")) >= 3) {
			print("Already done 3 gold Guzzlr quests!", "red");
			printGuzzlrQuest();
			return false;
		}
	} else if (choiceOption == 4) { // platinum
		if (to_int(get_property("_guzzlrPlatinumDeliveries")) >= 1) {
			print("Already done a platinum Guzzlr quest!", "red");
			printGuzzlrQuest();
			return false;
		}
	} else if (choiceOption != 2) { // bronze
		abort("incorrect choiceOption passed to getGuzzlrQuest");
	}

	visit_url("/inventory.php?tap=guzzlr", false, false);
	string pageString = run_choice(choiceOption);
	boolean success = pageString.contains_text("You select a ");
	if (success) {
		printGuzzlrQuest();
		set_property("_smm.GuzzlrLocationLockedWarningDone", "false");
	}
	return success;
}



boolean getGoldGuzzlrQuest() {
	if (onGuzzlrQuest()) {
		printGuzzlrQuest();
		return "guzzlrQuestTier".get_property() == "gold";
	}

	return getGuzzlrQuest(3);
}


// gets the next Guzzlr quest in descending order from platinum
// returns the quest tier (plat = 1, gold = 2, bronze = 3)
int getGuzzlrQuest() {
	int questTier = 3;
	int choiceOption = 2;

	if (onGuzzlrQuest()) {
		printGuzzlrQuest();
		string questTier = get_property("guzzlrQuestTier");
		return questTier == "platinum" ? 1 : questTier == "gold" ? 2 : 3;
	}

	if (get_property("_guzzlrPlatinumDeliveries").to_int() == 0) {
		questTier = 1;
		choiceOption = 4;
	} else if (get_property("_guzzlrGoldDeliveries").to_int() < 3) {
		questTier = 2;
		choiceOption = 3;
	}

	if (!getGuzzlrQuest(choiceOption))
		abort("failed getting a tier " + questTier + " guzzlr quest");
	return questTier;
}


void getAndCancelPlatinumGuzzlrQuest() {
	buffer pageText;
	string tweakOutfit = "";

	if ((get_property("questGuzzlr") == "unstarted") && (to_int(get_property("_guzzlrPlatinumDeliveries")) == 0))
		getGuzzlrQuest(4); // platinum

	if (get_property("guzzlrQuestTier") != "platinum") {
		print("getAndCancelPlatinumGuzzlrQuest: platinum quest already cancelled or a quest of a different tier is already started", "red");
		return;
	}

	// cancel the platinum quest and continue
	visit_url("/inventory.php?tap=guzzlr", false, false);
	run_choice(1);
	run_choice(5);
}



void summon_pants(string element_string, string sacrifice1, string sacrifice2, string sacrifice3) {
	if (have_item($item[pantogram pants])) {
		print("you already have your pants!");
		print_description($item[pantogram pants]);
		return;
	}

	string [stat] alignment_map = {
		$stat[muscle]:"1",
		$stat[mysticality]:"2",
		$stat[moxie]:"3"
	};
	string [string] element_map = {
		"hot":"1",
		"cold":"2",
		"spooky":"3",
		"sleaze":"4",
		"stench":"5"
	};
	string [string] sacrifice1_map = {
		"hp":"-1,0",
		"mp":"-2,0",
		"hp regen 1":to_int($item[red pixel potion]) + ",1",
		"hp regen 2":to_int($item[royal jelly]) + ",1",
		"hp regen 3":to_int($item[scented massage oil]) + ",1",
		"mp regen 1":to_int($item[cherry cloaca cola]) + ",1",
		"mp regen 2":to_int($item[bubblin' crude]) + ",1",
		"mp regen 3":to_int($item[glowing new age crystal]) + ",1",
		"-mp cost":to_int($item[baconstone]) + ",1",
		"red pixel potion":to_int($item[red pixel potion]) + ",1",
		"royal jelly":to_int($item[royal jelly]) + ",1",
		"scented massage oil":to_int($item[scented massage oil]) + ",1",
		"cherry cloaca cola":to_int($item[cherry cloaca cola]) + ",1",
		"bubblin' crude":to_int($item[bubblin' crude]) + ",1",
		"glowing new age crystal":to_int($item[glowing new age crystal]) + ",1",
		"baconstone":to_int($item[baconstone]) + ",1"
	};
	string [string] sacrifice2_map = {
		"weapon dmg":"-1,0",
		"spell dmg":"-2,0",
		"meat drop 1":to_int($item[taco shell]) + ",1",
		"meat drop 2":to_int($item[porquoise]) + ",1",
		"item drop 1":to_int($item[fairy gravy boat]) + ",1",
		"item drop 2":to_int($item[tiny dancer]) + ",1",
		"mus exp 1":to_int($item[knob goblin firecracker]) + ",3",
		"mys exp 1":to_int($item[razor-sharp can lid]) + ",3",
		"mox exp 1":to_int($item[spider web]) + ",3",
		"mus exp 2":to_int($item[synthetic marrow]) + ",5",
		"mys exp 2":to_int($item[haunted battery]) + ",5",
		"mox exp 2":to_int($item[the funk]) + ",5",
		"taco shell":to_int($item[taco shell]) + ",1",
		"porquoise":to_int($item[porquoise]) + ",1",
		"fairy gravy boat":to_int($item[fairy gravy boat]) + ",1",
		"tiny dancer":to_int($item[tiny dancer]) + ",1",
		"knob goblin firecracker":to_int($item[knob goblin firecracker]) + ",3",
		"razor-sharp can lid":to_int($item[razor-sharp can lid]) + ",3",
		"spider web":to_int($item[spider web]) + ",3",
		"synthetic marrow":to_int($item[synthetic marrow]) + ",5",
		"haunted battery":to_int($item[haunted battery]) + ",5",
		"the funk":to_int($item[the funk]) + ",5"
	};
	string [string] sacrifice3_map = {
		"-combat":"-1,0",
		"+combat":"-2,0",
		"init":to_int($item[bar skin]) + ",1",
		"crit":to_int($item[hamethyst]) + ",1",
		"fam":to_int($item[lead necklace]) + ",1",
		"candy":to_int($item[huge bowl of candy]) + ",1",
		"sea":to_int($item[sea salt crystal]) + ",1",
		"fishing":to_int($item[wriggling worm]) + ",1",
		"pool":to_int($item[8-ball]) + ",1",
		"avatar":to_int($item[moxie weed]) + ",1",
		"hilarity":to_int($item[ten-leaf clover]) + ",1",
		"bar skin":to_int($item[bar skin]) + ",1",
		"hamethyst":to_int($item[hamethyst]) + ",1",
		"lead necklace":to_int($item[lead necklace]) + ",1",
		"huge bowl of candy":to_int($item[huge bowl of candy]) + ",1",
		"sea salt crystal":to_int($item[sea salt crystal]) + ",1",
		"wriggling worm":to_int($item[wriggling worm]) + ",1",
		"8-ball":to_int($item[8-ball]) + ",1",
		"moxie weed":to_int($item[moxie weed]) + ",1",
		"ten-leaf clover":to_int($item[ten-leaf clover]) + ",1"
	};

	if (!(element_map contains element_string)) abort ("element_string value '" + element_string + "' unknown");
	if (!(sacrifice1_map contains sacrifice1)) abort ("sacrifice1 value '" + sacrifice1 + "' unknown");
	if (!(sacrifice2_map contains sacrifice2)) abort ("sacrifice2 value '" + sacrifice2 + "' unknown");
	if (!(sacrifice3_map contains sacrifice3)) abort ("sacrifice3 value '" + sacrifice3 + "' unknown");

	// visit the item link to prime the pump
	visit_url("/inv_use.php?which=3&pwd&whichitem=9573", true, false);

	string url_to_visit = "choice.php?whichchoice=1270&pwd&option=1&m=" + alignment_map[my_primestat()] +
																  "&e=" + element_map[element_string] +
																  "&s1=" + sacrifice1_map[sacrifice1] +
																  "&s2=" + sacrifice2_map[sacrifice2] +
																  "&s3=" + sacrifice3_map[sacrifice3];
	print("creating pantogram pants with: " + url_to_visit);
	visit_url(url_to_visit, true, false);

	if (!have_item($item[pantogram pants]))
		print("WARNING: pants not created, missing reagent?", "red");
	else
		print_description($item[pantogram pants]);
}



// is it safe to switch the january garbage tote to a different item without losing champagne charges
boolean isToteSwitchSafe(boolean changed,int champagne,int tree,int shirt) {
	return changed || max(champagne,tree,shirt)<=0;
}

boolean isToteSwitchSafe() {
	return isToteSwitchSafe(get_property("_garbageItemChanged").to_boolean(),
		have_item($item[broken champagne bottle]) ? get_property("garbageChampagneCharge").to_int() : 0,
		have_item($item[deceased crimbo tree]) ? get_property("garbageTreeCharge").to_int() : 0,
		have_item($item[makeshift garbage shirt]) ? get_property("garbageShirtCharge").to_int() : 0);
}



// prints the summary from the sausage-o-matic
void sausageSummary() {
	buffer grindSummary = visit_url("/inventory.php?action=grind", true, false);
	matcher desc_matcher = create_matcher("(It looks like your grinder needs .*? units\\.)", to_string(grindSummary));
	find(desc_matcher);
	print(group(desc_matcher, 1));
}


// use the Kramco sausage-o-matic to grind the given item and quantity
int sausageGrind(item grindItem, int qty) {
	buffer grind_page = visit_url("/choice.php?pwd&whichchoice=1339&option=1&qty=" + qty + "&iid=" + to_int(grindItem), true, false);
	matcher desc_matcher = create_matcher("filling counter increments by ([0-9,]+)", to_string(grind_page));
	find(desc_matcher);
	return to_int(group(desc_matcher, 1));
}


void grindForSausages() {
	assert(!inRonin(), "grindForSausages: use only in ronin -- grinds lots of things you care about");

	sausageSummary();
	int [item, string] grindMap;
	file_to_map("sausage_grind_map.txt", grindMap);
	foreach grindItem, pathName in grindMap {
		print("");
		int qty = available_amount(grindItem);
		if (qty > 0 && (pathName == "" || pathName == my_path())) {
			print("grinding " + grindItem + " x" + qty + "@" + grindMap[grindItem, pathName]);
			sausageGrind(grindItem, qty);
		}
	}
	sausageSummary();
}



// equip each familiar so that the shorter-order cook benefit happens
// presumably helps with maximize
void cycleFavouriteFamiliars() {
	use_familiar($familiar[Shorter-Order Cook]);
	if (have_item($item[blue plate]))
		equip($item[blue plate]);

	if (equipped_amount($item[blue plate]) == 0 && !smmUtilsConfirm("The Shorter-Order Cook isn't equipped with a blue plate... continue anyway?", true))
		abort("cycleFavouriteFamiliars");

	foreach fam in favorite_familiars() {
		use_familiar(fam);
	}
}



string getFloundrySpots() {
	assert(vipLoungeAvailable(), "can't access clan VIP lounge");

	if (get_property(kFloundrySpotsKey) == "") {
		buffer page = visit_url("/clan_viplounge.php?action=floundry", true, false);
		matcher desc_matcher = create_matcher("(<b>Good fishing spots today:.*?)</td>", to_string(page));

		assert(find(desc_matcher), "unable to find fishing spots");
		string rval = group(desc_matcher, 1);
		print("found good fishing spots: " + rval, "green");
		set_property(kFloundrySpotsKey, rval);
	}

	return get_property(kFloundrySpotsKey);
}

void printFloundrySpots() {
	print_html(getFloundrySpots());
}


boolean isFloundryLocation(location testLocation) {
	string page = getFloundrySpots();
	matcher desc_matcher = create_matcher(to_string(testLocation), page);
	if (find(desc_matcher))
		return true;
	return false;
}



// get the beach comb effect associated with the given choice number
void getBeachCombBuff(int effectNumber) {
	visit_url("/main.php?comb=1");
	visit_url("/choice.php?whichchoice=1388&pwd&option=3&buff=" + effectNumber);
	run_choice(5);
}


// save savAmt free beach combs and burn the rest #beachcomber #beach comber #beachcombing #beach combing #combbeach #comb beach
void burnFreeCombs(int saveAmt) {
	boolean unused;
	int combs = 11 - get_property("_freeBeachWalksUsed").to_int() - saveAmt;
	if (combs > 0)
		unused = cli_execute("combo " + combs);
}



// Unknown pages are not evidence of either a full or an exhausted battery.
int smmSpacegateEnergyFromPage(string page) {
 if (!page.contains_text("Spacegate Terminal")) return -1;
 matcher energy=create_matcher("Spacegate Energy remaining: <b><font size=\\+2>([0-9]+) </font>",page);
 if (energy.find()) {
  string quantity=energy.group(1);
  if (quantity.length()>2 || quantity.to_int()>20) return -1;
  return quantity.to_int();
 }
 // Native choice 1235 offers the seven dials before the gate is activated.
 if (page.contains_text("name=whichchoice value=1235") && page.contains_text("name=letter1") && page.contains_text("name=letter7")) return 20;
 return -1;
}

int spacegateEnergy() {
	string thePage = visit_url("/place.php?whichplace=spacegate&action=sg_Terminal");
	int energyLeft=smmSpacegateEnergyFromPage(thePage);
	if (energyLeft<0) abort("Spacegate terminal did not confirm its remaining energy; cached coordinates cannot establish an endpoint.");
	set_property("_spacegateTurnsLeft", energyLeft);
	return energyLeft;
}



int pocketProfessorLectures(int weight) {
	int rval = floor(square_root(weight - 1.0) + 1.0);
	if (familiar_equipped_equipment($familiar[Pocket Professor]) == $item[Pocket Professor memory chip])
		rval += 2;
	return rval;
}

int pocketProfessorLectures() {
	return pocketProfessorLectures(familiarWeight($familiar[Pocket Professor]));
}

int pocketProfessorLecturesAvailable() {
	return max(0, pocketProfessorLectures() - to_int(get_property("_pocketProfessorLectures")));
}

// uses the results of a simulated maximize to see the potential
int pocketProfessorLecturesPossiblyAvailable() {
	int base = familiar_weight($familiar[Pocket Professor]);
	int adj = numeric_modifier("Generated:_spec", "Familiar Weight");
	return pocketProfessorLectures(base + adj) - to_int(get_property("_pocketProfessorLectures"));
}



int baseCombatsToNextCatBurglarHeist() {
	int nextDrop = 10;
	int catBurglarCharge = to_int(get_property("_catBurglarCharge"));

	while (catBurglarCharge > nextDrop) {
		catBurglarCharge -= nextDrop;
		nextDrop *= 2;
	}

	return nextDrop;
}

int progressToNextCatBurglarHeist() {
	int nextDrop = 10;
	int catBurglarCharge = to_int(get_property("_catBurglarCharge"));

	while (catBurglarCharge > nextDrop) {
		catBurglarCharge -= nextDrop;
		nextDrop *= 2;
	}

	return catBurglarCharge;
}



int backupCameraUses() {
	return to_int(get_property("_backUpUses"));
}

int backupCameraUsesAvailable() {
	return 11 - backupCameraUses();
}



phylum snapperGuideMeToPhylum() {
	string snapperGuideMe = get_property("redSnapperPhylum");
	if (snapperGuideMe == "merkin") snapperGuideMe = "mer-kin";
	return to_phylum(snapperGuideMe);
}


void setRedNosedSnapperGuideMe(string aPhylum) {
// 	assert(my_familiar() == $familiar[Red-nosed Snapper]) "setting snapper's 'guide me' without the snapper equipped");
	if (my_familiar() != $familiar[Red-nosed Snapper])
		use_familiar($familiar[Red-nosed Snapper]);

	string propertyValue = aPhylum;
	if (aPhylum == "merkin") propertyValue = "mer-kin";
	if (aPhylum == "mer-kin") aPhylum = "merkin";

	if (get_property("redSnapperPhylum") != propertyValue) {
		visit_url('familiar.php?action=guideme&pwd', true, false);
		assert(handling_choice(), "setRedNosedSnapperGuideMe: should be handling a choice at this point");
		visit_url('choice.php?pwd&whichchoice=1396&option=1&cat=' + aPhylum, true, false);
	}
}



// fight the given monster, which must be one that we've already fought at least once this ascension
string timespinnerRecentFight(monster toFight) {
// 	use(1, $item[Time-Spinner]); // this doesn't get things started correctly for some reason
	visit_url("/inv_use.php?pwd&which=99&whichitem=9104&ajax=1", true, false);

	string aPage = run_choice(1); // return to a previous fight

	// testString will be present in the page if we've fought the monster before
	string testString = "<option value=\"" + to_int(toFight) + "\">" + toFight + "</option>";
	if (!aPage.contains_text(testString)) {
		run_choice(2); // maybe later
		return "";
	}

	return visit_url("/choice.php?pwd&whichchoice=1196&option=1&monid=" + to_int(toFight), true, false); // select the monster to fight
}


monster [] timespinnerRecentFightEconomics(boolean doPrint) {
	monster [int] rval;
	int idx;

	visit_url("/inv_use.php?pwd&which=99&whichitem=9104&ajax=1", true, false);
	string aPage = run_choice(1); // return to a previous fight
	run_choice(2); // "maybe later" get out of the choice

	matcher fightOptionMatcher = create_matcher("<option value=\"([0-9]+)\">(.+?)</option>", aPage);
	while (find(fightOptionMatcher)) {
		string optionString = group(fightOptionMatcher, 1);
		string nameString = group(fightOptionMatcher, 2);
		monster amon = optionString.to_int().to_monster();
		if (amon == $monster[none])
		    amon = group(fightOptionMatcher, 2).to_monster();
		assert(amon != $monster[none] || nameString == "-- Recall a monster before you spin the spinner. --", "didn't get a monster for string: " + nameString + ", id: " + optionString);
		rval[idx++] = amon;
	}

	sort rval by -value.monsterCurrentTotalMeatValue(false);

	if (doPrint)
		foreach i, amon in rval
			print("[" + amon.to_int() + "]" + amon + " @ " + amon.monsterCurrentTotalMeatValue(false));

	return rval;
}

monster [] timespinnerRecentFightEconomics() {
	return timespinnerRecentFightEconomics(true);
}



boolean canConsultColdMedicineCabinet() {
	int consultsRemaining = 5 - get_property("_coldMedicineConsults").to_int();
	int nextColdMedicineConsult = get_property("_nextColdMedicineConsult").to_int();
	return isColdMedicineWorkshed() && consultsRemaining > 0 && nextColdMedicineConsult <= total_turns_played()
		&& !smmWorkshedVisitorHeld($item[cold medicine cabinet]); // the scheduler's own consult only (#123)
}


// returns a ChoiceRecord for each CMC choice option with the item (not the Doctor Name) as the choiceString
ChoiceRecord [] coldMedicineCabinet(boolean shouldPrint) {
	ChoiceRecord [int] rval;
	string cabinetPage = visit_url("/campground.php?action=workshed", false, false); // use post?, encoded?

	string [int] itemStrings = xpath(cabinetPage, "//form//table//tr//td//table//tr//td//b/text()");
	foreach idx, itemString in itemStrings {
		ChoiceRecord cr = new ChoiceRecord(++idx, itemString);
		rval[idx] = cr;
		item it = itemString.to_item();
		if (shouldPrint) print(idx + ": " + itemString + " @ " + cheapest_price(it));
	}

	return rval;
}

ChoiceRecord [] coldMedicineCabinet() {
	return coldMedicineCabinet(true);
}


void getColdMedicineCabinetMedication() {
	int consultsRemaining = 5 - get_property("_coldMedicineConsults").to_int();
	int nextColdMedicineConsult = get_property("_nextColdMedicineConsult").to_int();
	print("coldMedicineCabinet consultsRemaining: " + consultsRemaining + " nextColdMedicineConsult=" + nextColdMedicineConsult + " (current turncount: " + total_turns_played() + ")", "green");
	if (!canConsultColdMedicineCabinet())
		abort("can't consult coldMedicineCabinet");

	ChoiceRecord [] cmcItems = coldMedicineCabinet(false);
	sort cmcItems by -mall_price(to_item(value.choiceString));
	foreach idx, cr in cmcItems {
		print("coldMedicineCabinet getting choice " + cr.choiceNum + ": " + cr.choiceString + " worth " + mall_price(cr.choiceString.to_item()), "blue");
		run_choice(cr.choiceNum);
		break;
	}
}



// returns the number of turns the NEXT cosmic bowling ball use will last
int cosmicBowlingBallDuration() {
	return 2 * get_property("_cosmicBowlingSkillsUsed").to_int() + 3;
}


// returns the number of turns until the cosmic bowling ball returns or -1 if it's in our inventory
int cosmicBowlingBallReturnCombats() {
	return get_property("cosmicBowlingBallReturnCombats").to_int();
}



// combat lover's locket #combat locket #combatlocket

// returns the monsters we've fought with the combat lover's locket, 3 per day, each has to be unique
boolean [monster] cllMonstersFought(boolean shouldPrint) {
	boolean [monster] rval;
	string monstersFoughtString = get_property("_locketMonstersFought");
	string [] monstersFought = monstersFoughtString.split_string(",");
	if (shouldPrint) print("monsters fought with the combat lover's locket:");
	foreach idx, monString in monstersFought {
		monster aMonster = monString.to_monster();
		if (aMonster == $monster[none]) continue; // empty string (no reminiscences) or an unrecognized entry: skip it, keep the rest
		rval[aMonster] = true;
		if (shouldPrint) print(aMonster);
	}
	return rval;
}

boolean [monster] cllMonstersFought() {
	return cllMonstersFought(true);
}

int cllNumMonstersFought() {
	return count(cllMonstersFought(false));
}


boolean cllHasFought(monster amon) {
	return cllMonstersFought(false) contains amon;
}



// Turns burn_timespinner (smmUnrestricted.ash) spends with minutesUsed of today's 10 minutes
// gone: a 3-minute fight from a recent fight while 3+ minutes remain, then a 1-minute trip way
// back in time per minute left. Each is a fight.
int timeSpinnerFightTurns(int minutesUsed) {
	int recentFights = minutesUsed <= 7 ? (7 - minutesUsed) / 3 + 1 : 0;
	return recentFights + max(0, 10 - minutesUsed - 3 * recentFights);
}

// Turns burnScavengeDaycare(budget) spends after `scavenges` scavenges today: each scavenge
// costs min(scavenges so far, 3) turns (the first is free), while the budget covers it.
int daycareScavengeTurns(int scavenges, int budget) {
	int spent = 0;
	while (budget >= min(scavenges, 3)) {
		int cost = min(scavenges, 3);
		budget -= cost;
		spent += cost;
		scavenges++;
	}
	return spent;
}

// Adventures good_night_adv (smmUnrestricted.ash) will spend after the nightcap, while
// overdrunk: fights started from an item or skill rather than a zone, plus Boxing Daycare
// scavenging. The nightcap is planned around this (diet.js asks for it): holding these
// adventures back until after the overdrink lets the day end closer to the rollover cap.
// Keep in step with good_night_adv. Counts only what costs a turn.
int goodNightAdvTurns(boolean shouldPrint) {
	int [string] parts;

	// fax: one turn-costing fight, if not used today (garbo may have used it)
	if (!get_property("_photocopyUsed").to_boolean()
		&& (item_amount($item[photocopied monster]) > 0 || (get_clan_lounge() contains $item[deluxe fax machine])))
		parts["fax"] = 1;

	// Time-Spinner: 3-minute fights from a recent fight while 3+ minutes remain
	// (burnTimeSpinnerRecentFights), then 1-minute trips way back in time
	if (available_amount($item[Time-Spinner]) > 0)
		parts["Time-Spinner"] = timeSpinnerFightTurns(get_property("_timeSpinnerMinutesUsed").to_int());

	// Combat Lover's Locket: one turn per reminiscence left
	if (available_amount($item[combat lover's locket]) > 0)
		parts["combat lover's locket"] = max(0, 3 - cllNumMonstersFought());

	// Boxing Daycare: burnScavengeDaycare(3) -- each scavenge costs min(scavenges so far, 3) turns
	if (get_property("daycareOpen").to_boolean())
		parts["Boxing Daycare scavenging"] = daycareScavengeTurns(get_property("_daycareGymScavenges").to_int(), 3);

	int total = 0;
	string desc = "";
	foreach what, turns in parts {
		total += turns;
		if (turns > 0) desc += (desc == "" ? "" : ", ") + turns + " " + what;
	}
	if (shouldPrint)
		print("good_night_adv will spend " + total + " adventures overdrunk" + (desc == "" ? "" : " (" + desc + ")"), "blue");
	return total;
}



// Halloween on a given KoL day: KoL's holiday list says so, or the day is
// October 31 (gameDate is yyyyMMdd).
boolean isHalloweenOn(string holidays, string gameDate) {
	return holidays.contains_text("Halloween") || gameDate.ends_with("1031");
}

boolean isHalloween() {
	return isHalloweenOn(holiday(), smmGameDate()); // the KoL day, not the computer's
}


// A way to spend any number of adventures while overdrunk, and what one of those adventures
// is worth in meat. good_night_adv spends the adventures that would pass the rollover cap on
// the best one (burnOverdrunkExcess in smmUnrestricted.ash); diet.js lets the nightcap pass
// the cap, instead of trimming it, when that is worth more than leaving the consumable out.
record OverdrunkSink {
	string name;
	int value;   // meat per adventure, net of any equipment slot the sink takes
	string how;  // gCLI command, with %d for the number of adventures
};

// Drunkula's wineglass takes the off-hand, so a turn farmed with it is worth a farming turn
// less the slot cost: the best off-hand it displaces, less the wineglass's own modifiers.

// The number a preference starts with, as KoL's diet.ash reads it but with thousands commas
// allowed ("1,000"), like the to_int() settings below; `unset` when it holds none.
float overdrunkSetting(string setting, float unset) {
	matcher number = create_matcher("^\\s*([-+]?(\\d+\\.?\\d*|\\.\\d+))", setting.replace_string(",", ""));
	return number.find() ? number.group(1).to_float() : unset;
}

// Meat a turn per point of the modifiers that matter for the slot cost, by default a fraction
// of the farming turn. The fractions and preferences are those of KoL's diet.ash
// (smmDietEffectModifiers); its many smaller modifiers do not move the cost enough to reorder
// the sinks at their default values.
float [string] overdrunkSlotRates(int farmingTurn) {
	float [string] fractions = { "Item Drop": 0.002, "Meat Drop": 0.001, "Familiar Weight": 0.005 };
	float [string] rates;
	foreach name, fraction in fractions
		rates[name] = overdrunkSetting(get_property("smm." + name.replace_string(" ", "") + "Value"), fraction * farmingTurn);
	return rates;
}

float overdrunkOffhandTurnValue(item it, float [string] rates) {
	float value = 0;
	foreach name, rate in rates value += numeric_modifier(it, name) * rate;
	return value;
}

// The slot cost with these off-hands to choose from, never below 0.
int overdrunkSlotCostFrom(boolean [item] offhands, float [string] rates) {
	float best = 0;
	foreach it in offhands best = max(best, overdrunkOffhandTurnValue(it, rates));
	return max(0, round(best - overdrunkOffhandTurnValue($item[Drunkula's wineglass], rates)));
}

// The slot cost: slotSetting (smm.WineglassSlotValue) when it is a number, else from the
// off-hands owned. Set the preference for an off-hand worth more than its modifiers (the
// Kramco Sausage-o-Matic's goblins).
int overdrunkWineglassSlotCost(string slotSetting, int farmingTurn) {
	boolean [item] owned;
	foreach it in $items[]
		if (it.to_slot() == $slot[off-hand] && it != $item[Drunkula's wineglass] && available_amount(it) > 0 && can_equip(it))
			owned[it] = true;
	return max(0, round(overdrunkSetting(slotSetting, overdrunkSlotCostFrom(owned, overdrunkSlotRates(farmingTurn)))));
}

// What a wineglass turn is worth, net of the off-hand. netSetting (smm.WineglassTurnValue) is
// your own net figure, taken as it is: nothing comes off it. Unset, it is a farming turn less
// the slot cost.
int overdrunkWineglassValue(string netSetting, string slotSetting, int farmingTurn) {
	if (netSetting != "") return netSetting.to_int();
	return max(0, farmingTurn - overdrunkWineglassSlotCost(slotSetting, farmingTurn));
}

// Available sinks, best first. Values come from these preferences, else the defaults noted.
// Each value is net of what the sink gives up: callers must not take the wineglass's off-hand
// off again.
OverdrunkSink [int] overdrunkSinks() {
	OverdrunkSink [int] sinks;
	// Hallowe'en: trick-or-treat blocks (about 5 adventures each) -- default: an adventure
	if (isHalloween())
		sinks[count(sinks)] = new OverdrunkSink("trick-or-treating",
			get_property("smm.TrickOrTreatTurnValue") == "" ? kTurnValue : get_property("smm.TrickOrTreatTurnValue").to_int(),
			"call smmHallo.ash %d");
	// Drunkula's wineglass: garbo farms Barf Mountain overdrunk with it in the off-hand.
	// smm.WineglassTurnValue is net of the off-hand; the default is garbo's own valueOfAdventure,
	// else smm.TurnValue, less smm.WineglassSlotValue or the best off-hand owned (above)
	if (available_amount($item[Drunkula's wineglass]) > 0 && can_equip($item[Drunkula's wineglass])) {
		int farmingTurn = get_property("valueOfAdventure").to_int() > 0 ? get_property("valueOfAdventure").to_int() : kTurnValue;
		sinks[count(sinks)] = new OverdrunkSink("Drunkula's wineglass (garbo)",
			overdrunkWineglassValue(get_property("smm.WineglassTurnValue"), get_property("smm.WineglassSlotValue"), farmingTurn),
			"garbo nodiet turns=%d");
	}
	// Beach Comb: combs past the 11 free ones cost an adventure each. Default 1,000: combing
	// finds mostly cheap beach items (set smm.BeachCombTurnValue to your own figure)
	if (available_amount($item[Beach Comb]) > 0)
		sinks[count(sinks)] = new OverdrunkSink("Beach Comb",
			get_property("smm.BeachCombTurnValue") == "" ? 1000 : get_property("smm.BeachCombTurnValue").to_int(),
			"combo %d");
	sort sinks by -value.value;
	return sinks;
}

// overdrunkSinks() for diet.js: "name|value;name|value", best first
string overdrunkSinkList() {
	string rval = "";
	foreach i, sink in overdrunkSinks()
		if (sink.value > 0) rval += (rval == "" ? "" : ";") + sink.name + "|" + sink.value;
	return rval;
}


void cllReminiscenceClearCache() {
	remove_property("_smm.CLLMonsters");
}


boolean [monster] cllLocalReminiscence(location atLocation) {
	boolean [monster] rval;
	boolean [monster] cllReminiscences = cllReminiscences();

	foreach aMonster, rate in appearance_rates(atLocation) {
		if (aMonster != $monster[none] && rate > 0.0 && (cllReminiscences contains aMonster))
			rval[aMonster] = true;
	}
	return rval;
}


void printCLLReminiscences() {
	print("all combat locket reminiscences:");
	printMonsterArray(cllReminiscences());
}

void printCLLNoReminiscences() {
	print("missing combat locket reminiscences:");
	foreach amon in $monsters[] {
		if (!amon.boss && !cllHasReminiscence(amon))
			print("[" + amon.to_int() + "]" + amon);
	}
}

void printCLLLocalReminiscence(location atLocation) {
	print("combat locket reminiscences in [" + atLocation.to_int() + "]" + atLocation + ":");
	printMonsterArray(cllLocalReminiscence(atLocation));
}


boolean [monster] cllLocalNoReminiscence(location atLocation) {
	boolean [monster] rval;

	// these locations don't have any knowable reminiscences -- can't detect these any other way right now
	if (atLocation == $location[Dreadsylvanian Woods] ||atLocation == $location[Dreadsylvanian Village] ||atLocation == $location[Dreadsylvanian Castle])
		return rval;

	boolean [monster] cllReminiscences = cllReminiscences();
	foreach aMonster, rate in appearance_rates(atLocation) {
		if (aMonster != $monster[none] && rate > 0.0 && !aMonster.boss
			&& !(cllReminiscences contains aMonster))
			rval[aMonster] = true;
	}
	return rval;
}

void printCLLLocalNoReminiscence(location atLocation) {
	print("missing combat locket reminiscences in [" + atLocation.to_int() + "]" + atLocation + ":");
	printMonsterArray(cllLocalNoReminiscence(atLocation));
}


void printCLLReminiscencesMatching(string monsterMatchString) {
	print("combat locket reminiscences matching '" + monsterMatchString + "':");

	boolean [monster] matchingRems;
	foreach amon in cllReminiscences() {
		string amonString = amon.to_lower_case();
		string matchingString = monsterMatchString.to_lower_case();
		if (amonString.contains_text(matchingString))
			matchingRems[amon] = true;
	}

	printMonsterArray(matchingRems);
}


monster [] cllNoReminiscencesMatchingPhylum(phylum matchingPhylum, boolean doPrint) {
	cprint(doPrint, "missing combat locket reminiscences matching phylum " + matchingPhylum + ":", "green");

	boolean [monster] matchingRems;
	monster [int] rval;
	boolean [monster] allRem = cllReminiscences();
	monster [int] monstersMatching = monstersMatchingPhylum(matchingPhylum, false);
	int idx;
	foreach idx, amon in monstersMatching {
		if (!amon.boss && !(allRem contains amon)) {
			matchingRems[amon] = true;
			rval[idx++] = amon;
		}
	}

	if (doPrint)
		printMonsterArray(matchingRems);
	return rval;
}


monster [] cllReminiscencesMatchingPhylum(phylum matchingPhylum, boolean doPrint) {
	cprint(doPrint, "combat locket reminiscences matching phylum " + matchingPhylum + ":");

	boolean [monster] matchingRems;
	monster [int] rval;
	int idx;
	foreach amon in cllReminiscences() {
		if (amon.monster_phylum() == matchingPhylum) {
			matchingRems[amon] = true;
			rval[idx++] = amon;
		}
	}

	if (doPrint)
		printMonsterArray(matchingRems);
	return rval;
}

monster [] cllReminiscencesMatchingPhylum(phylum matchingPhylym) {
	return cllReminiscencesMatchingPhylum(matchingPhylym, true);
}


monster [int] combatLoversLocketonomics(boolean doPrint) {
	boolean [monster] allMons = cllReminiscences();
	monster [int] sortableMons;
	int idx;
	foreach amon in allMons {
		sortableMons[idx++] = amon;
	}
	sort sortableMons by -value.monsterCurrentTotalMeatValue(false);

	if (doPrint)
		print("value of each combat lover's locket reminiscence at current +item/+meat: +" + item_drop_modifier().to_string("%.1f") + "% / +" + meat_drop_modifier().to_string("%.1f") + "%");

	foreach ind, amon in sortableMons {
		int monMeat = amon.monsterCurrentTotalMeatValue(false);
		if (doPrint)
			print(amon + ": " + monMeat);
	}
	if (doPrint)
		print("total monsters: " + idx);

	return sortableMons;
}

monster [int] combatLoversLocketonomics() {
	return combatLoversLocketonomics(true);
}



void sendAutumnaton() {
	boolean unused = cli_execute("autumnaton upgrade");
	string [] upgrades = split_string(get_property("autumnatonUpgrades"), ",");
	location [] orderedArray;
	location goTo;

	foreach idx, upgrade in kAutumnatonDesiredUpgrades {
		if ( ! arrayContains(upgrades, upgrade)) {
			print("sendAutumnaton: need upgrade: " + upgrade, "blue");
			boolean [location] testArray;
			foreach idx2, aloc in kAutumnatonUpgradeLocations[upgrade]
				testArray[aloc] = true;
			orderedArray = locationBaseEconomics(testArray, false, true);
			break;
		}
	}

	boolean [location] badLocs = { //  locations we can't get to if we're not in Ronin (which is the only time we'll be automatically sending the bot)
		$location[The Defiled Nook]: true, $location[The Defiled Cranny]: true, $location[The Defiled Alcove]: true, $location[The Defiled Niche]: true,
	};

	// return the highest value location, but don't return locations we can't reach
	int locIndex = 0;
	while (goTo == $location[none]) {
		if (count(orderedArray) == locIndex) { // default if we somehow run out of locations
			goTo = kAutumnatonLocation;
			break;
		}
		if (badLocs contains orderedArray[locIndex]) {
			locIndex++;
			continue;
		}
		goTo = orderedArray[locIndex];
	}

	cli_execute("autumnaton send " + goTo);
}


item [int] _gkTeaTreeItems;

item [] teaTreeItems() {
	if (count(_gkTeaTreeItems) == 0) {
		_gkTeaTreeItems = {
			$item[cuppa Activi tea],
			$item[cuppa Alacri tea],
			$item[cuppa Boo tea],
			$item[cuppa Chari tea],
			$item[cuppa Craft tea],
			$item[cuppa Cruel tea],
			$item[cuppa Dexteri tea],
			$item[cuppa Feroci tea],
			$item[cuppa Flamibili tea],
			$item[cuppa Flexibili tea],
			$item[cuppa Frost tea],
			$item[cuppa Gill tea],
			$item[cuppa Impregnabili tea],
			$item[cuppa Improprie tea],
			$item[cuppa Insani tea],
			$item[cuppa Irritabili tea],
			$item[cuppa Loyal tea],
			$item[cuppa Mana tea],
			$item[cuppa Mediocri tea],
			$item[cuppa Monstrosi tea],
			$item[cuppa Morbidi tea],
			$item[cuppa Nas tea],
			$item[cuppa Net tea],
			$item[cuppa Neuroplastici tea],
			$item[cuppa Obscuri tea],
			$item[cuppa Physicali tea],
			$item[cuppa Proprie tea],
			$item[cuppa Royal tea],
			$item[cuppa Serendipi Tea],
			$item[cuppa Sobrie tea],
			$item[cuppa Toast tea],
			$item[cuppa Twen tea],
			$item[cuppa Uncertain tea],
			$item[cuppa Vitali tea],
			$item[Cuppa Voraci tea],
			$item[cuppa Wit tea],
			$item[cuppa Yet tea],
		};
	}

	return _gkTeaTreeItems;
}

item [] bestTeaTree(boolean shouldPrint) {
	item [int] rval;
	int [item] lookupData;
	item [int] sortingData;
	int totalValue;
	foreach idx, it in teaTreeItems() {
		sortingData[idx] = it;
		totalValue += current_price(it);
	}

	sort sortingData by -value.current_price();

	int averageValue = totalValue / count(sortingData);
	int bestValue = current_price(sortingData[0]);
	cprint(shouldPrint, "best value: " + bestValue + ", 3*avg value: " + averageValue);

	rval[0] = sortingData[0];
	cprint(shouldPrint, rval[0]);
	if (bestValue < averageValue * 3) {
		rval[1] = sortingData[1];
		rval[2] = sortingData[2];
		cprint(shouldPrint, rval[1]);
		cprint(shouldPrint, rval[2]);
	}

	return rval;
}



// lazy init
item [int] _gkCargoCultistShortsPocketItems;

item [int] cargoCultistShortsPocketItems() {
	if (count(_gkCargoCultistShortsPocketItems) == 0) {
		_gkCargoCultistShortsPocketItems = {
			533 : $item[greasy desk bell],
			587 : $item[frost-rimed desk bell],
			590 : $item[uncanny desk bell],
			653 : $item[nasty desk bell],
			517 : $item[sizzling desk bell],

			567 : $item[alabaster bishop],
			523 : $item[alabaster king],
			275 : $item[alabaster knight],
			46 : $item[alabaster pawn],
			651 : $item[alabaster queen],
			111 : $item[alabaster rook],
			537 : $item[onyx bishop],
			88 : $item[onyx king],
			4 : $item[onyx knight],
			105 : $item[onyx pawn],
			506 : $item[onyx queen],
			197 : $item[onyx rook],

			284 : $item[Yeg's Motel toothbrush],
			177 : $item[Yeg's Motel hand soap],
			26 : $item[Yeg's Motel mouthwash],
			439 : $item[Yeg's Motel pillow mint],
			660 : $item[Yeg's Motel minibar key],
			121 : $item[Yeg's Motel alarm clock],
			642 : $item[Yeg's Motel sewing kit],
			409 : $item[Yeg's Motel ashtray],
			322 : $item[Yeg's Motel disposable razor],
			130 : $item[Yeg's Motel stationery],

			381 : $item[chocolate seal-clubbing club],
			477 : $item[chocolate turtle totem],
			654 : $item[chocolate pasta spoon],
			438 : $item[chocolate saucepan],
			430 : $item[chocolate disco ball],
			189 : $item[chocolate stolen accordion],
			331 : $item[extra-fancy ring setting],
			144 : $item[heavy necklace chain],
			403 : $item[precious piercing post],
			27 : $item[baconstone],
			510 : $item[blue pixel],
			167 : $item[green pixel],
			301 : $item[red pixel],
			184 : $item[star],
			199 : $item[line],
			50 : $item[fruitfilm],
			252 : $item[gnoll teeth],
			187 : $item[handful of bees],
			350 : $item[handful of drink tickets],
			28 : $item[handful of honey],
			481 : $item[handful of juicy garbage],
			158 : $item[handful of moss],
			129 : $item[handful of numbers],
			541 : $item[handful of sawdust],
			91 : $item[handful of sand],
			116 : $item[honey-dipped locust],
			569 : $item[loose teeth],
			631 : $item[rusty metal key],
			196 : $item[skeleton key],

			141 : $item[ancient vinyl coin purse],
			338 : $item[black pension check],
			157 : $item[collection of tiny spooky objects],
			281 : $item[CSA discount card],
			600 : $item[cursed piece of thirteen],
			38 : $item[fat wallet],
			512 : $item[Gathered Meat-Clip],
			109 : $item[handful of tips],
			419 : $item[old coin purse],
			417 : $item[old leather wallet],
			524 : $item[SMOOCH bottlecap],
			434 : $item[Warm Subject gift certificate],

			335 : $item[black paisley oyster egg],
			356 : $item[black plastic oyster egg],
			618 : $item[black polka-dot oyster egg],
			190 : $item[black striped oyster egg],
			212 : $item[blue paisley oyster egg],
			629 : $item[blue plastic oyster egg],
			475 : $item[blue polka-dot oyster egg],
			427 : $item[blue striped oyster egg],
			661 : $item[lavender paisley oyster egg],
			51 : $item[lavender plastic oyster egg],
			574 : $item[lavender polka-dot oyster egg],
			445 : $item[lavender striped oyster egg],
			276 : $item[mauve paisley oyster egg],
			255 : $item[mauve plastic oyster egg],
			622 : $item[mauve polka-dot oyster egg],
			453 : $item[mauve striped oyster egg],
			14 : $item[off-white paisley oyster egg],
			581 : $item[off-white plastic oyster egg],
			473 : $item[off-white polka-dot oyster egg],
			294 : $item[off-white striped oyster egg],
			3 : $item[puce paisley oyster egg],
			390 : $item[puce plastic oyster egg],
			605 : $item[puce polka-dot oyster egg],
			492 : $item[puce striped oyster egg],
			308 : $item[red paisley oyster egg],
			462 : $item[red plastic oyster egg],
			534 : $item[red polka-dot oyster egg],
			415 : $item[red striped oyster egg],
			313 : $item[yellow paisley oyster egg],
			223 : $item[yellow plastic oyster egg],
			137 : $item[yellow polka-dot oyster egg],
			315 : $item[yellow striped oyster egg],

			81 : $item[candy cane],
			122 : $item[ghuol egg],
			557 : $item[goat cheese],
			17 : $item[Handful of nuts and berries],
			429 : $item[handful of walnuts],
			485 : $item[nanite-infested candy cane],
			478 : $item[pigeon egg],
			268 : $item[blackberry],
			570 : $item[cherry],
			249 : $item[cranberries],
			489 : $item[grapefruit],
			413 : $item[grapes],
			65 : $item[kiwi],
			474 : $item[kumquat],
			33 : $item[lemon],
			300 : $item[lime],
			29 : $item[orange],
			41 : $item[papaya],
			599 : $item[raspberry],
			376 : $item[strawberry],
			396 : $item[tangerine],

			324 : $item[flask of moonshine],
			233 : $item[bottle of gin],
			426 : $item[bottle of rum],
			374 : $item[bottle of tequila],
			292 : $item[bottle of vodka],
			327 : $item[bottle of whiskey],
			94 : $item[boxed wine],
			324 : $item[flask of moonshine],

			310 : $item[Cold Hots candy],
			248 : $item[Comet Drop],
			636 : $item[cursed chocolate doubloon],
			287 : $item[daub-breaker],
			389 : $item[Drizzlers&trade; Black Licorice],
			627 : $item[dubious peppermint],
			265 : $item[elderly jawbreaker],
			546 : $item[Elvish delight],
			355 : $item[Everlasting Deckswabber],
			643 : $item[Finnish Fish],
			142 : $item[frostbite-flavored Hob-O],
			472 : $item[fry-oil-flavored Hob-O],
			491 : $item[Gabarbar],
			423 : $item[garbage-juice-flavored Hob-O],
			662 : $item[Glo-Pop],
			467 : $item[Good 'n' Slimy],
			483 : $item[government-issued candy],
			145 : $item[Gummi-DNA],
			455 : $item[Gummi-Gnauga],
			532 : $item[handful of hand chalk],
			493 : $item[handful of pine needles],
			173 : $item[Hersey&trade; SMOOCH],
			20 : $item[holly-flavored Hob-O],
			325 : $item[honey stick],
			518 : $item[Hot 'n' Scarys],
			460 : $item[leftover chocolate bar],
			286 : $item[licorice snake],
			74 : $item[Mallomarbles],
			280 : $item[marshroom],
			572 : $item[mutated candy lump],
			463 : $item[mystery lollipop],
			208 : $item[nasty gum],
			604 : $item[Necbro wafers],
			566 : $item[Now and Earlier],
			571 : $item[orange and black Crimboween candy],
			456 : $item[Pain Dip],
			525 : $item[piece of after eight],
			83 : $item[pile of candy],
			19 : $item[pixellated candy heart],
			392 : $item[PlexiPips],
			237 : $item[Pneumo bar],
			203 : $item[polyeaster egg],
			175 : $item[porcelain candy dish],
			639 : $item[rainbow jellybean],
			369 : $item[ribbon candy],
			106 : $item[Rock Pops],
			71 : $item[Senior Mints],
			304 : $item[Shrubble Bubble],
			101 : $item[Spechunky bar],
			346 : $item[Steal This Candy],
			397 : $item[Sterno-flavored Hob-O],
			93 : $item[strawberry-flavored Hob-O],
			76 : $item[Sugar Cog],
			450 : $item[sugar sphere],
			75 : $item[sugar-coated pine cone],
			229 : $item[Take Eleven Bar],
			333 : $item[Tallowcreme Halloween Pumpkin],
			311 : $item[Tasty Fun Good rice candy],
			649 : $item[violent pastilles],
			67 : $item[virgin jello shot],
			16 : $item[Wax Flask],
			25 : $item[Whenchamacallit bar],
			630 : $item[Wickers bar],
			404 : $item[Wint-O-Fresh mint],
			548 : $item[worst candy],
			488 : $item[Wrotz],
			217 : $item[Yolo&trade; chocolates],

			262 : $item[8-bit banana],
			146 : $item[abandoned candy],
			22 : $item[Aerheads],
			431 : $item[alphabet gum],
			580 : $item[Angry Farmer's Wife Candy],
			63 : $item[Atomic Pop],
			399 : $item[Bit O' Ectoplasm],
			79 : $item[Bit O' Quail Spleen],
			353 : $item[bone bons],
			60 : $item[Boss Drops],
			44 : $item[candied kobold],
			123 : $item[candy brain],
			169 : $item[candy chalk],
			87 : $item[candy crayons],
			414 : $item[candy skeleton],
			362 : $item[candy UFOs],
			529 : $item[children of the candy corn],
			578 : $item[chocolate filthy lucre],
			298 : $item[chocolate-covered caviar],
			78 : $item[cocoa chondrule],

			344 : $item[alien autoautopsy kit],
			351 : $item[bucket of fish juice],
			601 : $item[child-sized dracula cloak],
			536 : $item[conjured ice cream],
			8 : $item[creepy nursery rhyme],
			113 : $item[ectoplasm <i>au jus</i>],
			411 : $item[eldritch dough],
			498 : $item[enchanted muesli],
			408 : $item[forest spirit rattle],
			348 : $item[glass of warm milk],
			597 : $item[haunted flame],
			407 : $item[Illuminati earpiece],
			366 : $item[infrablack lipstick],
			495 : $item[ravenous eye],
			55 : $item[red-hot jawbreaker],
			168 : $item[shamanic ham],
			354 : $item[Shivering Ch&egrave;vre],
			616 : $item[skeletal banana],
			594 : $item[skeleton beans],
			476 : $item[Smart Bone Dust],
			607 : $item[tiny canopic jar],
			303 : $item[tube of villain white],
			135 : $item[unholy water],
			559 : $item[vial of swamp vapors],
		};
	}

	return _gkCargoCultistShortsPocketItems;
}



boolean [int] cargoPocketsEmptied(boolean shouldPrint) {
	boolean [int] rval;
	string [int] itemIds = get_property("cargoPocketsEmptied").split_string(",");
	foreach idx, idString in itemIds {
		int itID = idString.to_int();
		rval[itID] = true;
		if (cargoCultistShortsPocketItems() contains itID)
			cprint(shouldPrint, "pocket # " + idString + ": " + cargoCultistShortsPocketItems()[itID] + " @ " + cheapest_price(cargoCultistShortsPocketItems()[itID]));
		else
			cprint(shouldPrint, "pocket # " + idString + ": unknown");
	}
	return rval;
}

boolean [int] cargoPocketsEmptied() {
	return cargoPocketsEmptied(true);
}


int [] bestCargoPockets(boolean shouldPrint) {
	int [int] rval;
	int [item] lookupData;
	item [int] sortingData;
	foreach idx, it in cargoCultistShortsPocketItems() {
		lookupData[it] = idx;
		sortingData[idx] = it;
	}

	sort sortingData by -value.current_price();

	boolean [int] emptyPockets = cargoPocketsEmptied(false);

	int i;
	foreach idx, it in sortingData {
		int itNum = it.to_int();
		int pocketNum = lookupData[it];
		boolean isEmpty = emptyPockets contains pocketNum;
		if (!isEmpty) {
			cprint(shouldPrint, "pocket # " + pocketNum + ": " + it + " @ " + current_historical_price(it));
			rval[i++] = pocketNum;
		}
	}

	return rval;
}

int [] bestCargoPockets() {
	return bestCargoPockets(true);
}

int bestCargoPocket() {
	return bestCargoPockets(false)[0];
}



// group = -1 for all
boolean [item] iRefuseItems(int group) {
	item [] kIRefuseGroup1 = {$item[barbed-wire fence],
		$item[bat guano],
		$item[batgut],
		$item[big rock],
		$item[briefcase],
		$item[cog],
		$item[dead guy's piece of double-sided tape],
		$item[empty meat tank],
		$item[fat stacks of cash],
		$item[ghuol egg],
		$item[gnoll teeth],
		$item[hemp string],
		$item[hermit permit],
		$item[ice-cold fotie],
		$item[ice-cold sir schlitz],
		$item[ice-cold six-pack],
		$item[ice-cold Willer],
		$item[lihc eye],
		$item[loose teeth],
		$item[meat from yesterday],
		$item[pretty flower],
		$item[rat appendix],
		$item[rusty metal ring],
		$item[rusty metal shaft],
		$item[skeleton bone],
		$item[skewer],
		$item[spring],
		$item[sprocket],
		$item[ten-leaf clover],
		$item[uncooked chorizo],
		$item[valuable trinket],
		$item[worthless gewgaw],
		$item[worthless knick-knack],
		$item[worthless trinket]};
	item [] kIRefuseGroup2 = {$item[asbestos crossbow string],
		$item[asbestos stick],
		$item[asbestos sword hilt],
		$item[beer lens],
		$item[bloody clown pants],
		$item[box],
		$item[cast],
		$item[catgut],
		$item[chrome crossbow string],
		$item[chrome stick],
		$item[chrome sword hilt],
		$item[dead guy's watch],
		$item[disease],
		$item[enormous belt buckle],
		$item[flaming crutch],
		$item[hippopotamus skin],
		$item[leather mask],
		$item[linoleum crossbow string],
		$item[linoleum stick],
		$item[linoleum sword hilt],
		$item[Mad Train wine],
		$item[mesh cap],
		$item[mullet wig],
		$item[penguin skin],
		$item[pine-fresh air freshener],
		$item[pirate pelvis],
		$item[pr0n legs],
		$item[Ralph IX cognac],
		$item[razor-sharp can lid],
		$item[tenderizing hammer],
		$item[white lightning],
		$item[yak skin],
		$item[yeti fur]};
	item [] kIRefuseGroup3 = {$item[alphabet gum],
		$item[blood flower],
		$item[broken skull],
		$item[dirty hobo gloves],
		$item[disturbing fanfic],
		$item[felt],
		$item[filthy hippy poncho],
		$item[filthy poultice],
		$item[foon],
		$item[fruitcake],
		$item[furry pants],
		$item[gob of wet hair],
		$item[googly eye],
		$item[lead necklace],
		$item[length of string],
		$item[lovecat tail],
		$item[mob penguin cellular phone],
		$item[old coin purse],
		$item[old leather wallet],
		$item[picture of a dead guy's girlfriend],
		$item[pine tar],
		$item[plastic passion fruit],
		$item[[2108]rock],
		$item[sleaze nuggets],
		$item[spiked femur],
		$item[squashed frog],
		$item[stench powder],
		$item[stick],
		$item[stringy sinew],
		$item[stuffing],
		$item[tasket],
		$item[tooth],
		$item[urinal cake],
		$item[wooden block]};

	boolean [item] rval;

	if (group == 1 || group == -1)
		foreach idx, it in kIRefuseGroup1
			rval[it] = true;

	if (group == 2 || group == -1)
		foreach idx, it in kIRefuseGroup2
			rval[it] = true;

	if (group == 3 || group == -1)
		foreach idx, it in kIRefuseGroup3
			rval[it] = true;

	return rval;
}


void iRefuseEconomics() {
	int totalValue;
	foreach it in iRefuseItems(-1) {
		int itValue = cheapest_price(it);
		print(it + " @ " + cheapest_price(it));
	}
}


void printIRefuseSessionItems() {
	print("I Refuse! items acquired this session:");
	int totalValue;
	foreach it in iRefuseItems(-1) {
		int seshAmt = my_session_items(it);
		if (seshAmt > 0) {
			int itValue = cheapest_price(it);
			int gain = itValue * seshAmt;
			print(it + " @ " + cheapest_price(it) + ": " + seshAmt + ", total: " + gain);

			totalValue += gain;
		}
	}
	print("total value acquired: " + totalValue);
}



string sweetSynthesisHelper(item candyA, item candyB) {
	if (candyA == candyB)
		checkIfRunningOut(candyA, 200);
	else {
		checkIfRunningOut(candyA, 100);
		checkIfRunningOut(candyB, 100);
	}

    assert(available_amount(candyA) > 0 && available_amount(candyB) > 0, "not enough candy to synth!");
	return "synthesize " + candyA + ", " + candyB;
}

void sweetSynthesis(effect buff, int minimumNumberOfTurns) {
	if (my_spleen_use() >= spleen_limit()) {
		print("no spleen available to synth!", "red");
		return;
	}

//	if (buff == $effect[Synthesis: Collection])
//		cli_execute_if_needed(sweetSynthesisHelper($item[frostbite-flavored Hob-O], $item[Everlasting Deckswabber]), buff, minimumNumberOfTurns);
//	else if (buff == $effect[Synthesis: Greed])
///		cli_execute_if_needed(sweetSynthesisHelper($item[children of the candy corn], $item[Comet Drop]), buff, minimumNumberOfTurns);
//	else if (buff == $effect[Synthesis: Smart])
//		cli_execute_if_needed(sweetSynthesisHelper($item[Daffy Taffy], $item[candy stake]), buff, minimumNumberOfTurns);

	cli_execute_if_needed("synthesize " + buff, buff, minimumNumberOfTurns);
}



void setParkaMode(string modeString) {
	if ("parkaMode".get_property() == modeString)
		return;

	cli_execute("parka " + modeString);
}



// #Oliver's Place #milk-eyed sot #milky-eyed sot
// returns $location[none] if the quest is done, get's the quest if it isn't started
location sotsQuestLocation() {
    assert(!"_sotParcelReturned".get_property().to_boolean(), "sotsQuestLocation: milk-eyed sot's parcel already returned");

    // check the cached value
	string sotsQuestString = "_sotParcelLocation".get_property();
	assert(sotsQuestString != "-1", "milk-eyed sot's quest location not found (-1)");
	location sotsQuestLocation = sotsQuestString.to_location();
    if (sotsQuestLocation != $location[none]) return sotsQuestLocation;

    // looks like we haven't got the quest yet, let's get it
	string pageString = visit_url("/place.php?whichplace=speakeasy&action=olivers_sot", false, false);

	sotsQuestString = "_sotParcelLocation".get_property();
	sotsQuestLocation = sotsQuestString.to_location();
	assert(sotsQuestString != "-1", "milk-eyed sot's quest location not found (-1)");
	return sotsQuestLocation;
}



int spikolodonSpikesUsed() {
	return "_spikolodonSpikeUses".get_property().to_int();
}

int spikolodonSpikesAvailable() {
	return 5 - spikolodonSpikesUsed();
}


// returns the number of times (0-3) the Mayam Calendar is available to use
int mayamCalendarUsesAvailable() {
	int usesAvailable = 3;
    if ("_mayamSymbolsUsed".get_property().contains_text("yam4")) usesAvailable--;
    if ("_mayamSymbolsUsed".get_property().contains_text("clock")) usesAvailable--;
    if ("_mayamSymbolsUsed".get_property().contains_text("explosion")) usesAvailable--;

	return usesAvailable;
}


int cinchUsed() {
	return "_cinchUsed".get_property().to_int();
}


int cinchRestsUsed() {
	return "_cinchoRests".get_property().to_int();
}


int freeRestsAvailableNow(int total, int used) {
	if (used < 0) return 0;
	return max(0, total - used);
}

int freeRestsAvailableNow() {
	return freeRestsAvailableNow(total_free_rests(), get_property("timesRested").to_int());
}


record SmmCinchRecoveryState {
 int cinch; int free; int allowed; int held; boolean equipped; boolean active;
 int meat; int turns; int adventures; string epoch;
};
boolean smmCinchRecoveryTestMode;
SmmCinchRecoveryState smmCinchRecoveryTestState;
string smmCinchRecoveryTestAction;
SmmCinchRecoveryState smmCinchRecoveryState() {
 if (smmCinchRecoveryTestMode) return smmCinchRecoveryTestState;
 SmmCinchRecoveryState state;
 state.cinch=100-cinchUsed(); state.free=freeRestsAvailableNow();
 int [string] costs; costs["rest.free"]=1;
 state.allowed=smmRPAllowedUses(state.free,costs);
 state.held=smmRPReservedForOthers("cinch.points",smmRPOwner(),smmRPReservations());
 state.equipped=equipped_amount($item[Cincho de Mayo])>0;
 state.active=my_id()>0 && can_interact() && current_round()==0 && !handling_choice();
 state.meat=my_meat(); state.turns=total_turns_played(); state.adventures=my_adventures(); state.epoch=smmRPEpoch();
 return state;
}
boolean smmCinchRecoveryRest() {
 if (!smmCinchRecoveryTestMode) return cli_execute("rest free");
 if (smmCinchRecoveryTestAction=="") abort("Cincho recovery fixture requires an action callback");
 string action=smmCinchRecoveryTestAction;
 return call boolean action();
}

// Refill only usable Cinch, preserving held points and free rests. Each step
// must confirm both a free-rest charge and Cinch gain before another request.
boolean readyCinch(int minCinch) {
 if (minCinch<0 || minCinch>100) return false;
 if (minCinch==0) return true;
 while (true) {
  SmmCinchRecoveryState state=smmCinchRecoveryState();
  if (!state.active || state.cinch<0 || state.cinch>100 || state.held<0 || state.held+minCinch>100) return false;
  if (state.cinch-state.held>=minCinch) return true;
  if (!state.active || !state.equipped || state.free<1 || state.allowed<1) return false;
  // Snapshot scalars: ASH record assignment aliases mutable fixture/native state.
  int cinch=state.cinch; int free=state.free; int meat=state.meat;
  int turns=state.turns; int adventures=state.adventures; string epoch=state.epoch;
  if (!smmCinchRecoveryRest()) return false;
  state=smmCinchRecoveryState();
  if (!state.active || !state.equipped || state.cinch<=cinch || state.free!=free-1
      || state.meat!=meat || state.turns!=turns || state.adventures!=adventures || state.epoch!=epoch) return false;
 }
 return false;
}


int cinchCurrentlyAvailable() {
	return 100 - cinchUsed();
}



// Tests only. rufusCallTestAction names a string fn(int choice) that stands in for the pay phone;
// while it is set, the map stands in for the Rufus properties and the items (by name) we have,
// since KoLmafia keeps no character properties while logged out.
string rufusCallTestAction;
string [string] rufusTestState;

string rufusProperty(string name) {
	return rufusCallTestAction == "" ? get_property(name) : rufusTestState[name];
}

int rufusQuestStage() {
	return questStage("questRufus", rufusProperty("questRufus"));
}

boolean rufusHave(item it) {
	return rufusCallTestAction == "" ? have_item(it) : rufusTestState contains it.to_string();
}

// calls Rufus and picks the given quest, returns the response page
string rufusCall(int choice) {
	if (rufusCallTestAction != "") {
		string action = rufusCallTestAction;
		return call string action(choice);
	}
	visit_url("/inv_use.php?pwd&which=3&whichitem=11169", true, false);
	return run_choice(choice);
}

// what Rufus's page says once the quest for that choice is taken, "" for a choice that is no quest
string rufusQuestResponse(int choice) {
	if (choice == 1) return "You tell Rufus you'll defeat the shadow entity for him";
	if (choice == 2) return "You tell Rufus you'll retrieve the artifact for him";
	if (choice == 3) return "You tell Rufus you'll bring him the items he wants";
	return "";
}

// choice: 1 = fight entity; 2 = get shadow quest item; 3 = get regular shadow items
void getRufusQuest(int choice) {
	string expected = rufusQuestResponse(choice);
	assert(expected != "", "getRufusQuest: no Rufus quest for choice " + choice);
	assert(rufusQuestStage() < 0, "rufus quest already started?");

	// we don't have a quest, and the quest is ready to pick up, so pick it up
	string pageString = rufusCall(choice);
	assert(pageString.contains_text(expected), "we didn't get the right response, we expect '" + expected + "' from page " + pageString);

	// an items quest is finished (step1) as soon as it is taken if we already hold the 3 items
	int stage = rufusQuestStage();
	assert(stage == 0 || (choice == 3 && stage == 1), "tried to start the Rufus quest, but it isn't started");
}

// The quest postAdventure takes when none is active: the boss (1), or the artifact (2) once
// readyRufusQuestForGarbo has been called today. KoLmafia clears the property at rollover.
string kRufusQuestChoiceKey = "_smm.rufusQuestChoice";
int rufusQuestChoice() {
	return rufusProperty(kRufusQuestChoiceKey) == "2" ? 2 : 1;
}

// takes a new Rufus quest if none is active. Not while we hold the lodestone: a bug in
// kolmafia resets the quest progress when we use it.
void takeRufusQuestIfNone() {
	if (rufusQuestStage() < 0 && !rufusHave($item[Rufus's shadow lodestone]))
		getRufusQuest(rufusQuestChoice());
}

// true if a Rufus boss is still to be fought. A started quest of unknown type counts as a boss.
boolean rufusBossActive() {
	string type = rufusProperty("rufusQuestType");
	return rufusQuestStage() == 0 && type != "artifact" && type != "items";
}

// Call before garbo starts (#118). garbo can't beat a Rufus boss, but finishes an artifact quest by
// itself, in the Labyrinth of Shadows that then replaces the boss. Takes an artifact quest if none is
// active, and makes postAdventure take artifact quests for the rest of the day.
// Returns true if garbo won't meet a boss. Returns false if a boss quest is already active: Rufus
// has no way to drop one, so the caller has to beat the boss first, or not take that quest at all.
boolean readyRufusQuestForGarbo() {
	if (rufusCallTestAction == "") set_property(kRufusQuestChoiceKey, "2");
	else rufusTestState[kRufusQuestChoiceKey] = "2";
	if (rufusHave($item[closed-circuit pay phone]))
		takeRufusQuestIfNone();
	if (!rufusBossActive()) return true;
	print("readyRufusQuestForGarbo: the Rufus boss quest (" + rufusProperty("rufusQuestTarget") + ") is still active and can't be dropped", "orange");
	return false;
}



// requires code to reset the monster property when the quest is done, which I've put in postAdventure
// DEPRECATED
monster rufusMonster() {
	if ($item[Rufus's shadow lodestone].have_item())
		return $monster[none];

	string monString = "rufusDesiredEntity".get_property();
	if (monString == "") {
		// check the quest to see if we already got it
		clear_quest_log_cache();
		string questString = quest("Rufus's Goofin'");
		if (questString == "") {
			// get the quest
			assert(false, "todo");
		}
		matcher monsterMatcher = create_matcher("Rufus wants you to go into a Shadow Rift and defeat a (.*?)\\.", questString);
		assert(monsterMatcher.find(), "rufusMonster: didn't find monster in the quest string");
		monString = group(monsterMatcher, 1);
	}

	return monString.to_monster();
}



void drinkStillsuitDistillate() {
	visit_url("inventory.php?action=distill&pwd", true, false);
	run_choice(1);
}



int aprilBandTubaUses() {
	return "_aprilBandTubaUses".get_property().to_int();
}

int aprilBandTubaUsesAvailable() {
	return 3 - aprilBandTubaUses();
}



int mcHugeLargeAvalancheUses() {
	return "_mcHugeLargeAvalancheUses".get_property().to_int();
}

int mcHugeLargeAvalancheUsesAvailable() {
	return 3 - mcHugeLargeAvalancheUses();
}



// -------------------------------------
// CAMPGROUND UTILS
// -------------------------------------

void printCampground() {
	foreach anItem, amt in get_campground() {
		print(anItem + ": " + amt);
	}
}

boolean haveCampgroundItem(item checkItem) {
	foreach anItem, amt in get_campground() {
		if (anItem == checkItem) return true;
	}
	return false;
}


int freeRestsPossible() {
	return freeRestsAvailableNow()
		+ ((!"_mayamSymbolsUsed".get_property().contains_text("chair") && mayamCalendarUsesAvailable() >= 1) ? 5 : 0) // use the Mayam Calendar with the chair icon in the outer ring
		+ spleenRoom(); // use spleen item Nightmare Fuel
}




// Match KoL's smmDTCinchRestore. The first five rests restore 30 each,
// then 25, 20, 15, 10 and 5 for every subsequent rest.
int cinchForRests(int rests, int cinchoRests) {
	if (rests <= 0 || cinchoRests < 0) return 0;
	int gain = 0;
	while (rests > 0 && cinchoRests < 9) {
		gain += min(30, 50 - 5 * cinchoRests);
		cinchoRests += 1;
		rests -= 1;
	}
	return gain + 5 * rests;
}

int cinchForRests(int rests) {
	return cinchForRests(rests, 0);
}


// Total spendable across uses, assuming we spend before each refill would cap.
int cinchPossibleWithFreeRests() {
	return cinchCurrentlyAvailable() + cinchForRests(freeRestsAvailableNow(), cinchRestsUsed());
}


// -------------------------------------
// BANISH UTILITIES
// -------------------------------------

int [skill] banishSkillMapData() {
	int [skill] banishSkillMap = {
		$skill[Batter Up!] : kIndefiniteBanish,
		$skill[KGB tranquilizer dart] : 20,
		$skill[Throw Latte on Opponent] : 30,
		$skill[Reflex Hammer] : 30,
		$skill[Show Your Boring Familiar Pictures] : 100,
		$skill[Show them your ring] : 60,
		$skill[Asdon Martin: Spring-Loaded Front Bumper] : 30,
		$skill[Snokebomb] : 30,
		$skill[Feel Hatred] : 50,
		$skill[Breathe Out] : 20,
		$skill[Bowl a Curveball] : cosmicBowlingBallDuration(),
		$skill[%fn\, Release the Patriotic Screech!] : 100,
		$skill[Spring Kick] : kIndefiniteBanish,
		$skill[licorice rope] : kIndefiniteBanish,
		$skill[Sea *dent: Throw a Lightning Bolt] : kIndefiniteBanish,
	};

	return banishSkillMap;
}



// returns the turns a given banish skill is in effect for
int banishedTurnsPerCast(skill banish_skill) {
	string source=smmRPBanisherName(banish_skill);
	if (banisher_queue_size(source)>0) {
		int duration=banisher_duration(source);
		return duration<0 ? kIndefiniteBanish : duration;
	}
	return banishSkillMapData()[banish_skill];
}


// Some native banisher names are item names or shortened skill names.
skill smmBanishSkill(string source) {
	switch (to_lower_case(source)) {
	case "mafia middle finger ring": return $skill[Show them your ring];
	case "spring-loaded front bumper": return $skill[Asdon Martin: Spring-Loaded Front Bumper];
	case "patriotic screech": return $skill[%fn\, Release the Patriotic Screech!];
	case "sea *dent": return $skill[Sea *dent: Throw a Lightning Bolt];
	case "heartstone %banish": return to_skill(7587);
	case "saber force": return $skill[Use the Force];
	}
	return to_skill(source);
}

BanishTrackRecord [] parseBanishedMonsters(string banishes) {
	string [int, int] parser = group_string(banishes, "([^:]+):([^:]+):(\\d+)");
	BanishTrackRecord [int] rval;
	int rvalIndex = 0;
	foreach i in parser {
		rval[rvalIndex].targettedMonster = to_monster(parser[i][1]);
		rval[rvalIndex].skillUsed = smmBanishSkill(parser[i][2]);
		rval[rvalIndex].turnUsed = to_int(parser[i][3]);
		rvalIndex++;
	}
	return rval;
}

BanishTrackRecord [] parseBanishedMonsters() {
	return parseBanishedMonsters(get_property("banishedMonsters"));
}

BanishTrackRecord [] parseBanishedPhyla(string banishes) {
	string [int, int] parser = group_string(banishes, "([^:]+):([^:]+):(\\d+)");
	BanishTrackRecord [int] rval;
	int rvalIndex = 0;
	foreach i in parser {
		rval[rvalIndex].targettedPhylum = to_phylum(parser[i][1]);
		rval[rvalIndex].skillUsed = smmBanishSkill(parser[i][2]);
		rval[rvalIndex].turnUsed = to_int(parser[i][3]);
		rvalIndex++;
	}
	return rval;
}

BanishTrackRecord [] parseBanishedPhyla() {
	return parseBanishedPhyla(get_property("banishedPhyla"));
}

int smmBanishRemaining(BanishTrackRecord br, int turn) {
	int duration=banishedTurnsPerCast(br.skillUsed);
	if (br.skillUsed==$skill[none] || duration<=0) return -1;
	// Rollover clears these native records; do not expire them after 500 turns.
	if (duration==kIndefiniteBanish) return kIndefiniteBanish;
	return max(-1,br.turnUsed+duration-turn);
}

boolean smmBanishAffectsLocation(BanishTrackRecord br, location zone) {
	if (zone==$location[none]) return true;
	if (br.targettedMonster!=$monster[none]) return contains_monster(zone,br.targettedMonster);
	foreach i, foe in get_monsters(zone)
		if (foe.phylum==br.targettedPhylum) return true;
	return false;
}

int smmBanishSourceRemaining(skill source,location zone,int turn,BanishTrackRecord [int] records) {
	int remaining=-1;
	foreach i, br in records if (br.skillUsed==source && smmBanishAffectsLocation(br,zone))
		remaining=max(remaining,smmBanishRemaining(br,turn));
	return remaining;
}

int smmMonsterBanishRemaining(monster foe,int turn,BanishTrackRecord [int] monsters,BanishTrackRecord [int] phyla) {
	int remaining=-1;
	foreach i, br in monsters if (br.targettedMonster==foe) remaining=max(remaining,smmBanishRemaining(br,turn));
	foreach i, br in phyla if (br.targettedPhylum==foe.phylum) remaining=max(remaining,smmBanishRemaining(br,turn));
	return remaining;
}

int smmMonsterBanishRemaining(monster foe) {
	return smmMonsterBanishRemaining(foe,my_turncount(),parseBanishedMonsters(),parseBanishedPhyla());
}

// returns the number of turns remaining in the banish, or -1 if it is not in effect
// based on the property "banishedMonsters" and "banishedPhyla"
int turnsRemainingInBanish(skill aBanisher, location aLocation) {
	if (aBanisher==$skill[none]) return -1;
	return max(smmBanishSourceRemaining(aBanisher,aLocation,my_turncount(),parseBanishedMonsters()),
		smmBanishSourceRemaining(aBanisher,aLocation,my_turncount(),parseBanishedPhyla()));
}


// returns the longest-duration skill that is banishing the monster or $skill[none] if no skill is banishing it
skill monsterBanisherAtLocation(monster amon, location aLocation) {
	BanishTrackRecord [] banishedPhyla = parseBanishedPhyla();
	BanishTrackRecord [] banishedMonsters = parseBanishedMonsters();
	skill rval;
	int longestBanish = 0;

	foreach i, br in banishedPhyla {
		int banishDuration = smmBanishRemaining(br,my_turncount());
		if (br.targettedPhylum == amon.phylum && banishDuration > longestBanish) {
			rval = br.skillUsed;
			longestBanish = banishDuration;
		}
	}

	foreach i, br in banishedMonsters {
		int banishDuration = smmBanishRemaining(br,my_turncount());
		if (br.targettedMonster == amon && banishDuration > longestBanish) {
			rval = br.skillUsed;
			longestBanish = banishDuration;
		}
	}

	return rval;
}


// returns a map from monster banished at aLocation to the skill that banished it
skill [monster] monsterBanishedMap(location aLocation, boolean shouldPrint) {
	assert(aLocation != $location[none], "need a location to count banished monsters");
	skill [monster] monsterBanishedMap;

	foreach idx, mon in get_monsters(aLocation) {
		skill banishSkill = monsterBanisherAtLocation(mon, aLocation);
		int turnsRemainingInBanish = smmMonsterBanishRemaining(mon);
// 		print(mon + ": " + turnsRemainingInBanish);
		if (turnsRemainingInBanish > 0) {
			monsterBanishedMap[mon] = banishSkill;
			cprint(shouldPrint, mon + " banished by " + banishSkill + " for " + turnsRemainingInBanish + " turns");
		}
	}

	return monsterBanishedMap;
}

// returns the number of monsters actually banished at the given location
int banishesInEffect(location aLocation) {
	assert(aLocation != $location[none], "need a location to count banished monsters");
	int totalBanishes = 0;

	foreach idx, mon in get_monsters(aLocation)
		if (monsterBanisherAtLocation(mon, aLocation) != $skill[none])
			totalBanishes++;

	return totalBanishes;
}

int banishesInEffect() {
	return banishesInEffect($location[none]);
}


// true if using the given banisher at the given location (or anywhere if aLocation is none)
boolean using_banish(skill aBanisher, location aLocation) {
	return turnsRemainingInBanish(aBanisher,aLocation)>0;
}

// is the banisher being used anywhere?
boolean using_banish(skill aBanisher) {
	return using_banish(aBanisher, $location[none]);
}

// This item banish lasts until rollover; Mafia removes its record then.
boolean smmGingerbreadOrderInUse(string banishes, location zone) {
	string [int,int] entries=group_string(banishes,"([^:]+):([^:]+):(\\d+)");
	foreach i in entries
		if (to_lower_case(entries[i][2])=="gingerbread restraining order"
			&& (zone==$location[none] || contains_monster(zone,to_monster(entries[i][1])))) return true;
	return false;
}

int unbanished(location aLocation) {
// 	print("number of monsters: " + number_monsters(aLocation, false) + ", banishes in effect: " + banishesInEffect(aLocation));
	return number_monsters(aLocation, false);
}


// count monsters who aren't targets and aren't banished
int unbanishedNonTargets(location aLocation, monster [] someTargets) {
	int rval = 0;
	float [monster] monsterMap = appearance_rates(aLocation);
	foreach m in monsterMap {
		//print("testing monster: " + m);
		if (m != $monster[none] && monsterMap[m] > 0) {
			boolean found = false;
			foreach targetIndex in someTargets {
				//print("testing target: " + someTargets[targetIndex]);
				if (someTargets[targetIndex] == m) {
					found = true;
					break;
				}
			}
			if (!found)
				rval++;
		}
	}
	return rval;
}


// returns the status of all banishes in an array
// a banish will be "available" if it is castable/usable, AND either availableWhenInUse is true or the banish is not
// currently being used in the given location (or in any location if location is 'none')
// set availableWhenInUse to false when you want to ensure your banishes are not overwritten
// set availableWhenInUse to true when you are changing locations and all banishes are available to use even if they are being used elsewhere
int smmMonodentLightningUses(int used) { return used<0 ? 0 : max(0,11-used); }

PrioritySkillRecord [int] banishSkillData(boolean availableWhenInUse, location aLocation, int maxPerTurnCost) {
	PrioritySkillRecord tempBSR;
	boolean isInCombat = inCombat();
	int basePriority = 3;
	int lowCostPriority = 1;
	int highCostPriority = 4;
	boolean costIsGood;
	PrioritySkillRecord [int] bsrArray;
	int i = 0;

	// only the Licorice Rope and Restraining Order will banish in the Gingerbread City
	boolean isGingerbreadCityLoc = aLocation == $location[Gingerbread Train Station] || aLocation == $location[Gingerbread Civic Center] || aLocation == $location[Gingerbread Industrial Zone]
		|| aLocation == $location[Gingerbread Upscale Retail District] || aLocation == $location[Gingerbread Sewers];

	// Lightning consumes a paid turn and replaces one persistent banish slot.
	// Charge the whole turn, rather than spreading it across unmeasured future
	// encounters; keep this behind the ordinary free banish priorities.
	tempBSR = new PrioritySkillRecord($skill[Sea *dent: Throw a Lightning Bolt],$item[Monodent of the Sea]);
	tempBSR.meatCost = max(1,kTurnValue);
	tempBSR.priority = highCostPriority+0.5;
	tempBSR.usesAvailable = smmMonodentLightningUses(get_property("_seadentLightningUsed").to_int());
	tempBSR.isAvailableNow = available_amount(tempBSR.theItem)>0 && maxPerTurnCost>=tempBSR.meatCost
		&& (equipped_amount(tempBSR.theItem)>0 || (!isInCombat && can_equip(tempBSR.theItem) && canEquipWithExistingAutomatedDressup(tempBSR.theItem)))
		&& (availableWhenInUse || !using_banish(tempBSR.theSkill,aLocation)) && !isGingerbreadCityLoc;
	bsrArray[i++] = tempBSR;

	// Asdon Martin: Spring-Loaded Front Bumper
	tempBSR = new PrioritySkillRecord($skill[Asdon Martin: Spring-Loaded Front Bumper], $item[none]);
	tempBSR.meatCost = costOfAsdonMartinFuel(50);
	costIsGood = maxPerTurnCost >= (tempBSR.meatCost / banishedTurnsPerCast($skill[Asdon Martin: Spring-Loaded Front Bumper]));
	tempBSR.priority = (costIsGood ? lowCostPriority : highCostPriority) + 0.1;
	tempBSR.usesAvailable = kUnlimitedUses;
	tempBSR.isAvailableNow = costIsGood && isAsdonWorkshed() && !asdonAutomationHeld() && turnsRemainingInBanish($skill[Asdon Martin: Spring-Loaded Front Bumper], aLocation) == -1 && get_fuel() >= 50 && !isGingerbreadCityLoc;
	bsrArray[i++] = tempBSR;

	// Batter Up!
	tempBSR = new PrioritySkillRecord($skill[Batter Up!]);
	if ( ! $slot[weapon].equipped_item().item_type().contains_text("club"))
		tempBSR.theItem = have_item($item[oversized sparkler]) ? $item[oversized sparkler] : $item[sea-worn candlestick];
	tempBSR.meatCost = kTurnValue;
	costIsGood = maxPerTurnCost >= (tempBSR.meatCost / 20); // banishes for the rest of the day, using 20 as duration
	tempBSR.priority = (costIsGood ? lowCostPriority : highCostPriority) + 0.2;
	tempBSR.usesAvailable = kUnlimitedUses;
	boolean weildingAClub = item_type(equipped_item($slot[weapon])).contains_text("club") || (item_type(equipped_item($slot[weapon])).contains_text("sword") && have_effect($effect[Iron Palms]) > 0);
	tempBSR.isAvailableNow = costIsGood && my_class() == $class[seal clubber] && my_fury() >= 5 && (weildingAClub || !isInCombat) && (availableWhenInUse || !using_banish($skill[Batter Up!], aLocation)) && !isGingerbreadCityLoc;
	bsrArray[i++] = tempBSR;

	// Breathe Out
	tempBSR = new PrioritySkillRecord();
	tempBSR.theSkill = $skill[Breathe Out];
	tempBSR.theItem = $item[none];
	tempBSR.meatCost = mall_price($item[hot jelly]) + kSpleenValue;
	costIsGood = maxPerTurnCost >= (tempBSR.meatCost / banishedTurnsPerCast($skill[Breathe Out]));
	tempBSR.priority = (costIsGood ? lowCostPriority : highCostPriority) + 0.2;
	tempBSR.usesAvailable = spleen_limit() - my_spleen_use();
	tempBSR.isAvailableNow = costIsGood && have_skill($skill[Breathe Out]) && (availableWhenInUse || !using_banish($skill[Breathe Out], aLocation)) && !isGingerbreadCityLoc;
	bsrArray[i++] = tempBSR;

	// Patriotic Eagle grants this skill while it is the active familiar.
	tempBSR = new PrioritySkillRecord();
	tempBSR.theSkill = $skill[%fn\, Release the Patriotic Screech!];
	tempBSR.theFamiliar = $familiar[Patriotic Eagle];
	tempBSR.meatCost = kTurnValue;
	costIsGood = maxPerTurnCost >= (tempBSR.meatCost / banishedTurnsPerCast($skill[%fn\, Release the Patriotic Screech!]));
	tempBSR.priority = (costIsGood ? lowCostPriority : highCostPriority) + 0.3; // lower priority because it takes a bit to recharge and we don't generally want to use it unless we call for it explicitly
	tempBSR.usesAvailable = "screechCombats".get_property().to_int() == 0 ? 1 : 0;
	tempBSR.isAvailableNow = costIsGood && have_skill($skill[%fn\, Release the Patriotic Screech!]) && (availableWhenInUse || !using_banish($skill[%fn\, Release the Patriotic Screech!], aLocation)) && !isGingerbreadCityLoc;
	bsrArray[i++] = tempBSR;

	// Show them your ring
	tempBSR = new PrioritySkillRecord();
	tempBSR.theSkill = $skill[Show them your ring];
	tempBSR.theItem = $item[mafia middle finger ring];
	tempBSR.priority = basePriority + 0.1;
	tempBSR.usesAvailable = to_boolean(get_property("_mafiaMiddleFingerRingUsed")) ? 0 : 1;
	tempBSR.isAvailableNow = (equipped_amount($item[mafia middle finger ring]) > 0 || (!isInCombat && canEquipWithExistingAutomatedDressup($item[mafia middle finger ring]))) && !isGingerbreadCityLoc;
	bsrArray[i++] = tempBSR;

	// Throw Latte on Opponent
	tempBSR = new PrioritySkillRecord($skill[Throw Latte on Opponent], $item[Latte lovers member's mug]);
	tempBSR.priority = basePriority + 0.2;
	SmmLatteState latte = smmLatteState();
	tempBSR.usesAvailable = latte.free + (latte.banishReady ? 1 : 0);
	tempBSR.isAvailableNow = ((equipped_amount($item[Latte lovers member's mug]) > 0
		 || (!isInCombat && canEquipWithExistingAutomatedDressup($item[Latte lovers member's mug])))
		&& (availableWhenInUse || !using_banish($skill[Throw Latte on Opponent], aLocation)))
		&& !isGingerbreadCityLoc;
	bsrArray[i++] = tempBSR;

	// Show Your Boring Familiar Pictures
	tempBSR = new PrioritySkillRecord($skill[Show Your Boring Familiar Pictures], $item[familiar scrapbook]);
	tempBSR.priority = basePriority + 0.3; // we want these to be spent after the others
	tempBSR.usesAvailable = to_int(get_property("scrapbookCharges")) / 100;
	tempBSR.isAvailableNow = ((equipped_amount($item[familiar scrapbook]) > 0 && have_skill($skill[Show Your Boring Familiar Pictures]))
		 || (!isInCombat && canEquipWithExistingAutomatedDressup($item[familiar scrapbook])))
		&& (availableWhenInUse || !using_banish($skill[Show Your Boring Familiar Pictures], aLocation))
		&& !isGingerbreadCityLoc;
	bsrArray[i++] = tempBSR;

	// KGB tranquilizer dart
	tempBSR = new PrioritySkillRecord();
	tempBSR.theSkill = $skill[KGB tranquilizer dart];
	tempBSR.theItem = $item[Kremlin's Greatest Briefcase];
	tempBSR.priority = basePriority + 0.2;
	tempBSR.usesAvailable = 3 - to_int(get_property("_kgbTranquilizerDartUses"));
	tempBSR.isAvailableNow = (equipped_amount($item[Kremlin's Greatest Briefcase]) > 0 || (!isInCombat && canEquipWithExistingAutomatedDressup($item[Kremlin's Greatest Briefcase])))
		&& (availableWhenInUse || !using_banish($skill[KGB tranquilizer dart], aLocation))
		&& !isGingerbreadCityLoc;
	bsrArray[i++] = tempBSR;

	// Lil' Doctor&trade; bag
	tempBSR = new PrioritySkillRecord();
	tempBSR.theSkill = $skill[Reflex Hammer];
	tempBSR.theItem = $item[Lil' Doctor&trade; bag];
	tempBSR.priority = basePriority + 0.2;
	tempBSR.usesAvailable = 3 - to_int(get_property("_reflexHammerUsed"));
	tempBSR.isAvailableNow = (equipped_amount($item[Lil' Doctor&trade; bag]) > 0 || (!isInCombat && canEquipWithExistingAutomatedDressup($item[Lil' Doctor&trade; bag])))
		&& (availableWhenInUse || !using_banish($skill[Reflex Hammer], aLocation))
		&& !isGingerbreadCityLoc;
	bsrArray[i++] = tempBSR;

	// Cosmic Bowling Ball
	tempBSR = new PrioritySkillRecord();
	tempBSR.theSkill = $skill[Bowl a Curveball];
	tempBSR.theItem = $item[none];
	tempBSR.priority = basePriority + 0.3; // could be the same as snoke and feel hatred, since it checks uses first, and this will always have more uses than those
	tempBSR.usesAvailable = kUnlimitedUses;
	tempBSR.isAvailableNow = (have_item($item[cosmic bowling ball]) || have_skill($skill[Bowl Straight Up])) && !get_property(kDressupSelectorKey).contains_text("item")
		&& !isGingerbreadCityLoc && !isOverdrunk(); // ready and we're NOT wearing +item outfit
	bsrArray[i++] = tempBSR;

	// Snokebomb
	tempBSR = new PrioritySkillRecord();
	tempBSR.theSkill = $skill[Snokebomb];
	tempBSR.theItem = $item[none];
	tempBSR.priority = basePriority + 0.4;
	tempBSR.usesAvailable = 3 - to_int(get_property("_snokebombUsed"));
	tempBSR.isAvailableNow = (availableWhenInUse || !using_banish($skill[Snokebomb], aLocation)) && !isGingerbreadCityLoc;
	bsrArray[i++] = tempBSR;

	// Feel Hatred
	tempBSR = new PrioritySkillRecord();
	tempBSR.theSkill = $skill[Feel Hatred];
	tempBSR.theItem = $item[none];
	tempBSR.priority = basePriority + 0.4;
	tempBSR.usesAvailable = 3 - to_int(get_property("_feelHatredUsed"));
	tempBSR.isAvailableNow = (availableWhenInUse || !using_banish($skill[Feel Hatred], aLocation)) && !isGingerbreadCityLoc;
	bsrArray[i++] = tempBSR;

	// Spring Kick
	tempBSR = new PrioritySkillRecord();
	tempBSR.theSkill = $skill[Spring Kick];
	tempBSR.theItem = $item[spring shoes];
	tempBSR.meatCost = kTurnValue;
	costIsGood = maxPerTurnCost >= (tempBSR.meatCost / banishedTurnsPerCast($skill[Spring Kick]));
	tempBSR.priority = (costIsGood ? lowCostPriority : highCostPriority);
	tempBSR.usesAvailable = kUnlimitedUses;
	tempBSR.isAvailableNow = (equipped_amount($item[spring shoes]) > 0 || (!isInCombat && canEquipWithExistingAutomatedDressup($item[spring shoes])))
		&& (availableWhenInUse || !using_banish($skill[Spring Kick], aLocation))
		&& !isGingerbreadCityLoc;
	bsrArray[i++] = tempBSR;


	// licorice rope
	tempBSR = new PrioritySkillRecord();
	tempBSR.theSkill = $skill[licorice rope];
	tempBSR.theItem = $item[none];
	tempBSR.priority = basePriority + 0.1;
	tempBSR.usesAvailable = kUnlimitedUses;
	tempBSR.isAvailableNow = (availableWhenInUse || !using_banish($skill[licorice rope], aLocation)) && isGingerbreadCityLoc;
	bsrArray[i++] = tempBSR;

	// gingerbread restraining order
	tempBSR = new PrioritySkillRecord();
	tempBSR.theSkill = $skill[none];
	tempBSR.theItem = $item[gingerbread restraining order];
	tempBSR.meatCost = current_price($item[gingerbread restraining order]);
	tempBSR.priority = basePriority + 0.2; // could be the same as snoke and feel hatred, since it checks uses first, and this will always have more uses than those
	tempBSR.usesAvailable = item_amount($item[gingerbread restraining order]);
	tempBSR.isAvailableNow = (availableWhenInUse || !smmGingerbreadOrderInUse(get_property("banishedMonsters"),aLocation)) && isGingerbreadCityLoc;
	bsrArray[i++] = tempBSR;

	return bsrArray;
}

PrioritySkillRecord [int] banishSkillData(location aLocation, int maxPerTurnCost) {
	return banishSkillData(false, aLocation, maxPerTurnCost);
}

// Sustained costs per productive combat, not a complete daily spending model.
// Explicit named rates let a caller add its own measured recurring sources.
int perAdventureCost(location zone, float [string] perTurnCosts) {
	float total;
	foreach source, rate in perTurnCosts total+=max(0,rate);
	// Ultrahydrated lasts five productive turns after one refresh adventure.
	if (zone==$location[The Oasis]) total+=max(0,kTurnValue)/5.0;
	return total>=kMaxInt ? kMaxInt : ceil(total).to_int();
}

int perAdventureCost(location zone) {
	float [string] sources;
	if (isAsdonWorkshed()) {
		if (drivingAsdonMartin()) sources["Asdon driving"]=costOfAsdonMartinFuel(37)/30.0;
		if (using_banish($skill[Asdon Martin: Spring-Loaded Front Bumper],zone))
			sources["Asdon bumper"]=costOfAsdonMartinFuel(50)/30.0;
	}
	return perAdventureCost(zone,sources);
}


void printBanishPriorityArray(boolean availableWhenInUse, boolean isInCombat, location aLocation, int maxPerTurnCost) {
	printPSRArray(banishSkillData(availableWhenInUse, aLocation, maxPerTurnCost));
}

void printBanishPriorityArray() {
	printPSRArray(banishSkillData(false, to_location(get_property("lastAdventure")), kMaxInt));
}


// how many banishes do we have available right now? the fact that a banish is already in use doesn't matter
int banishesAvailable(int maxPerTurnCost) {
	return skillsAvailable(banishSkillData(true, $location[none], maxPerTurnCost), maxPerTurnCost);
}


// returns the shortest existing banish -- i.e. the number of turns until at least 1 banish runs out
int turnsUntilBanishNeeded(location aLocation) {
	int rval = kMaxInt;
	foreach amon, banisher in monsterBanishedMap(aLocation, false) {
		int banishDuration = smmMonsterBanishRemaining(amon);
		print(amon + " banished for " + banishDuration + " turns");
		if (banishDuration > 0 && banishDuration < rval)
			rval = banishDuration;
	}
	return rval;
}


// banish selection:
// start by looking at priorities as ints, and select the set of banishes with the same lowest priority, and where usesAvailable > 0 and isAvailableNow is true
// within the set of banishes with the same integer priority, select the banishes with the highest usesAvailable
// within the set of banishes with the same integer priority and the same number of usesAvailable, select the banish with the highest fractional priority
PrioritySkillRecord banishToUse(PrioritySkillRecord [] skillData, location aLocation, int maxPerTurnCost, PrioritySkillRecord [] excludedBanishes) {
	boolean isInCombat = inCombat();
	if (!isInCombat) refillLatteIfRequired();
	if (maxPerTurnCost > 0 && !isInCombat && isAsdonWorkshed())
		ensureAsdonMartinFuel(50);

	return skillToUse(skillData, aLocation, maxPerTurnCost, excludedBanishes);
}

// banish selection:
// start by looking at priorities as ints, and select the set of banishes with the same lowest priority, and where usesAvailable > 0 and isAvailableNow is true
// within the set of banishes with the same integer priority, select the banishes with the highest usesAvailable
// within the set of banishes with the same integer priority and the same number of usesAvailable, select the banish with the highest fractional priority
PrioritySkillRecord banishToUse(location aLocation, int maxPerTurnCost, PrioritySkillRecord [] excludedBanishes) {
	PrioritySkillRecord [] skillData = banishSkillData(false, aLocation, maxPerTurnCost);
	return banishToUse(skillData, aLocation, maxPerTurnCost, excludedBanishes);
}

PrioritySkillRecord banishToUse(PrioritySkillRecord [] skillData, location aLocation, int maxPerTurnCost) {
	PrioritySkillRecord [] excludedBanishes;
	return banishToUse(skillData, aLocation, maxPerTurnCost, excludedBanishes);
}

PrioritySkillRecord banishToUse(location aLocation, int maxPerTurnCost) {
	PrioritySkillRecord [] skillData = banishSkillData(false, aLocation, maxPerTurnCost);
	PrioritySkillRecord [] excludedBanishes;
	return banishToUse(skillData, aLocation, maxPerTurnCost, excludedBanishes);
}

PrioritySkillRecord banishToUse(location aLocation) {
	return banishToUse(aLocation, 0);
}



// -------------------------------------
// FREE RUNAWAY UTILITIES
// -------------------------------------

// returns the status of all monster replacers
PriorityRecord [int] freeRunawaySkillData() {
	boolean isInCombat = inCombat();
	PriorityRecord tempPR;
	int basePriority = 3;
	PriorityRecord [int] prArray;
	int i = 0;

	// Spring Away
	tempPR = new PriorityRecord();
	tempPR.customCombatString = "skill Spring Away;";
	tempPR.maximizeString = "equip spring shoes";
	tempPR.meatCost = 0;
	tempPR.priority = basePriority - 0.5;
	tempPR.usesAvailable = kUnlimitedUses;
	tempPR.isAvailableNow = (equipped_amount($item[spring shoes]) > 0 || (!isInCombat && canEquipWithExistingAutomatedDressup($item[spring shoes])))
	    && have_effect($effect[Everything Looks Green]) == 0;
	prArray[i++] = tempPR;

	return prArray;
}

PriorityRecord chooseFreeRunawaySkill() {
	PriorityRecord [int] excludedSkills;
	return skillToUse(freeRunawaySkillData(), $location[none], kMaxInt, excludedSkills);
}



PrioritySkillRecord [int] freeRunawayItemData(int fishCount,int fishPrice,boolean accordionThief,int parasolCount,int parasolPrice,int parasolUses,int maxCost) {
	PrioritySkillRecord [int] choices;
	int smokeCost=max(0,fishPrice);
	int parasolCost=ceil(max(0,parasolPrice)/10.0);
	choices[0]=new PrioritySkillRecord($skill[none],$item[fish-oil smoke bomb],0,smokeCost,1,max(0,fishCount),
		accordionThief && fishCount>0 && smokeCost<=maxCost);
	choices[1]=new PrioritySkillRecord($skill[none],$item[peppermint parasol],0,parasolCost,2,max(0,3-parasolUses),
		parasolCount>0 && parasolUses>=0 && parasolUses<3 && parasolCost<=maxCost);
	return choices;
}

PrioritySkillRecord [int] freeRunawayItemData(int maxCost) {
	return freeRunawayItemData(item_amount($item[fish-oil smoke bomb]),historical_price($item[fish-oil smoke bomb]),
		my_class()==$class[Accordion Thief],item_amount($item[peppermint parasol]),
		have_item($item[peppermint parasol]) ? mall_price($item[peppermint parasol]) : 0,
		get_property("parasolUsed").to_int(),maxCost);
}

// Preserve the ActionRecord API while using the shared priority selector.
ActionRecord chooseFreeRunaway(int maxPerRunawayCost) {
	PrioritySkillRecord [int] excluded;
	PrioritySkillRecord chosen=skillToUse(freeRunawayItemData(maxPerRunawayCost),$location[none],maxPerRunawayCost,excluded);
	return new ActionRecord(false,false,chosen.theSkill,chosen.theItem);
}

boolean canFreeRunaway(int maxPerRunawayCost) {
	ActionRecord theAction = chooseFreeRunaway(maxPerRunawayCost);
	return theAction.skillToUse != $skill[none] || theAction.itemToUse != $item[none];
}



// -------------------------------------
// REPLACE MONSTER UTILITIES
// -------------------------------------

// returns the status of all monster replacers
PrioritySkillRecord [int] replaceMonsterSkillData() {
	boolean isInCombat = inCombat();
	PrioritySkillRecord tempPSR;
	int basePriority = 3;
	PrioritySkillRecord [int] psrArray;
	int i = 0;

	// Macrometeorite
	tempPSR = new PrioritySkillRecord();
	tempPSR.theSkill = $skill[Macrometeorite];
	tempPSR.theItem = $item[none];
	tempPSR.priority = basePriority;
	tempPSR.usesAvailable = 10 - to_int(get_property("_macrometeoriteUses"));
	tempPSR.isAvailableNow = have_skill($skill[Macrometeorite]);
	psrArray[i++] = tempPSR;

	// Powerful Glove
	int batteryPowerUsed = to_int(get_property("_powerfulGloveBatteryPowerUsed"));
	int usesAvailable = (100 - batteryPowerUsed) / 10;
	boolean isAvailableNow = (equipped_amount($item[Powerful Glove]) > 0 || (!isInCombat && canEquipWithExistingAutomatedDressup($item[Powerful Glove])));
	tempPSR = new PrioritySkillRecord($skill[CHEAT CODE: Replace Enemy], $item[Powerful Glove], 0, 0, basePriority, usesAvailable, isAvailableNow);
	psrArray[i++] = tempPSR;

	return psrArray;
}

PrioritySkillRecord chooseReplaceMonsterSkill() {
	PrioritySkillRecord [int] excludedSkills;
	return skillToUse(replaceMonsterSkillData(), $location[none], kMaxInt, excludedSkills);
}


boolean canReplaceMonster() {
	PrioritySkillRecord chosenReplaceMonsterSkill = chooseReplaceMonsterSkill();
	boolean rval = ((chosenReplaceMonsterSkill.theSkill != $skill[none]) && (chosenReplaceMonsterSkill.usesAvailable > 0) && chosenReplaceMonsterSkill.isAvailableNow);

	if (rval)
		print("we can replace monsters");
	else
		print("we can't replace monsters");

	return rval;
}



// -------------------------------------
// INSTA KILL UTILITIES
// -------------------------------------
// an insta-kill/instakill/insta kill is an auto-kill that takes no turns, these are all from IotM

// monsters that cannot be insta-killed but aren't bosses
boolean [monster] gkNoInstaKillMonsters = {
	$monster[angry ghost] : true,
};

// returns the status of all free kill skills in an array
PrioritySkillRecord [int] instaKillSkillData() { // #free kill #freekill
	boolean isInCombat = inCombat();
	PrioritySkillRecord tempPSR;
	int basePriority = 3;
	PrioritySkillRecord [int] psrArray;
	int i = 0;

	// Gingerbread Mob Hit
	tempPSR = new PrioritySkillRecord();
	tempPSR.theSkill = $skill[Gingerbread Mob Hit];
	tempPSR.theItem = $item[none];
	tempPSR.priority = basePriority;
	tempPSR.usesAvailable = to_boolean(get_property("_gingerbreadMobHitUsed")) ? 0 : 1;
	tempPSR.isAvailableNow = true;
	psrArray[i++] = tempPSR;

	// Chest X-Ray
	tempPSR = new PrioritySkillRecord();
	tempPSR.theSkill = $skill[Chest X-Ray];
	tempPSR.theItem = $item[Lil' Doctor&trade; bag];
	tempPSR.priority = basePriority;
	tempPSR.usesAvailable = 3 - to_int(get_property("_chestXRayUsed"));
	tempPSR.isAvailableNow = (equipped_amount($item[Lil' Doctor&trade; bag]) > 0 || (!isInCombat && canEquipWithExistingAutomatedDressup($item[Lil' Doctor&trade; bag])));
	psrArray[i++] = tempPSR;

	// Shattering Punch
	tempPSR = new PrioritySkillRecord();
	tempPSR.theSkill = $skill[Shattering Punch];
	tempPSR.theItem = $item[none];
	tempPSR.priority = basePriority;
	tempPSR.usesAvailable = 3 - to_int(get_property("_shatteringPunchUsed"));
	tempPSR.isAvailableNow = true;
	psrArray[i++] = tempPSR;

	// Everfull Dart Holster
	tempPSR = new PrioritySkillRecord();
	tempPSR.theSkill = $skill[Darts: Aim for the Bullseye];
	//tempPSR.theSkill = $skill[[7521]Darts: Aim for the Bullseye];
	tempPSR.theItem = $item[Everfull Dart Holster];
	tempPSR.priority = basePriority - 1; // high priority because we have many free uses
	tempPSR.usesAvailable = kMaxInt;
	tempPSR.isAvailableNow = equipped_amount($item[Everfull Dart Holster]) >= 1 && have_effect($effect[Everything Looks Red]) == 0;
	psrArray[i++] = tempPSR;

	// Free for all
	tempPSR = new PrioritySkillRecord();
	tempPSR.theSkill = $skill[Free-for-all];
	tempPSR.theItem = $item[none];
	tempPSR.priority = basePriority - 2; // free built-in skill
	tempPSR.usesAvailable = kMaxInt;
	tempPSR.isAvailableNow = my_class() == $class[Pig Skinner] && have_effect($effect[Everything Looks Red]) == 0;
	psrArray[i++] = tempPSR;

	return psrArray;
}


// counts only free kills that chooseInstaKillSkill() could pick right now: usable now and allowed by
// the resource planner. Unlimited entries (Dart Holster, Free-for-all) report kMaxInt uses even when
// unusable, so counting them unconditionally made this always positive. Capped at kMaxInt.
int instaKillsAvailable() {
	int rval;
	foreach idx, psr in instaKillSkillData() {
		if (!psr.isAvailableNow) continue;
		int uses = smmRPAllowedSkillUses(psr.theSkill, psr.usesAvailable);
		if (uses <= 0) continue;
		if (uses >= kMaxInt - rval) return kMaxInt;
		rval += uses;
	}
	return rval;
}


PrioritySkillRecord chooseInstaKillSkill() {
	PrioritySkillRecord [int] excludedSkills;

	if (!inCombat() && isAsdonWorkshed())
		ensureAsdonMartinFuel(100);
	return skillToUse(instaKillSkillData(), $location[none], kMaxInt, excludedSkills);
}



// -------------------------------------
// FREE COMBATS
// -------------------------------------
// a free combat is a combat with a specific monster that doesn't take a turn
// includes dressing up for the specific monster

// returns the status of all free kill skills in an array
AdventureRecord [int] freeCombatData() {
	AdventureRecord [int] arArray;
	AdventureRecord tempAR;
	int idx = 0;

	if ("_glitchMonsterFights".get_property().to_int() < available_amount($item[[glitch season reward name]]))
		arArray[idx++] = new AdventureRecord($location[none], $skill[none], $item[none], "grindGlitchSeasonReward"); // Glitch Season reward

	int glFightsAvailable = 3 - to_int(get_property("_godLobsterFights"));
	if (glFightsAvailable > 0)
		for gli from 1 to glFightsAvailable
			arArray[idx++] = new AdventureRecord($location[none], $skill[none], $item[none], "burnNextGodLobster");

	if (!to_boolean(get_property("_eldritchTentacleFought")))
		arArray[idx++] = new AdventureRecord($location[none], $skill[none], $item[none], "grindEldritchTentacle");
	if (!to_boolean(get_property("_eldritchHorrorEvoked")))
		arArray[idx++] = new AdventureRecord($location[none], $skill[none], $item[none], "grindEldritchHorror");

	if (!"_molehillMountainUsed".get_property().to_boolean())
		arArray[idx++] = new AdventureRecord($location[none], $skill[none], $item[none], "grindMolehillMountain");

	if (canAugustSkill(8))
		arArray[idx++] = new AdventureRecord($location[none], $skill[Aug. 8th: Cat Day!], $item[none], "grindCatDay");
	if (canAugustSkill(22))
		arArray[idx++] = new AdventureRecord($location[none], $skill[Aug. 22nd: Tooth Fairy Day!], $item[none], "grindToothFairy");

    if ("_aprilBandTomUses".get_property().to_int() < 3 && available_amount($item[Apriling band quad tom]) > 0) {
        for i from 1 to 3 - "_aprilBandTomUses".get_property().to_int()
    		arArray[idx++] = new AdventureRecord($location[none], $skill[none], $item[Apriling band quad tom], "burnNextAprilingBandQuadTom");
    }

	// seal clubber fights
// 	if (my_class() == $class[seal clubber]) {
// 		while (infernalSealFights() > 0) {
// 			if (available_amount($item[figurine of a sleek seal]) >= infernalSealFights())
// 				grindSeals($item[figurine of a sleek seal]);
// 			else
// 				grindSeals($item[figurine of an ancient seal]);
// 		}
// 	}

	return arArray;
}


int freeCombatsAvailable() {
	return count(freeCombatData());
}


AdventureRecord chooseFreeCombat() {
	return freeCombatData()[0];
}



// -------------------------------------
// YELLOW RAY UTILITIES
// -------------------------------------
// a yellow ray/yellow-ray/yellowray forces all items to drop, or all non-conditional items to drop
// usually it will end combat, and sometimes without a turn spent
// these are all from IotM

// returns the status of all yellow skills in an array
PrioritySkillRecord [int] yellowRaySkillData() {
	boolean isInCombat = inCombat();
	PrioritySkillRecord tempPSR;
	int basePriority = 3;
	PrioritySkillRecord [int] psrArray;
	int i = 0;

	// Asdon Martin: Spring-Loaded Front Bumper
	tempPSR = new PrioritySkillRecord($skill[Asdon Martin: Missile Launcher]);
	tempPSR.theItem = $item[none];
	tempPSR.meatCost = 2800;
	tempPSR.priority = basePriority;
	tempPSR.usesAvailable = to_boolean(get_property("_missileLauncherUsed")) ? 0 : 1;
	tempPSR.isAvailableNow = isAsdonWorkshed() && !asdonAutomationHeld() && get_fuel() >= 100;
	psrArray[i++] = tempPSR;

	// Disintegrate -- yellow rocket is better
// 	tempPSR = new PrioritySkillRecord($skill[Disintegrate]);
// 	tempPSR.theItem = $item[none];
// 	tempPSR.meatCost = kTurnValue;
// 	tempPSR.mpCost = 150;
// 	tempPSR.priority = basePriority;
// 	tempPSR.usesAvailable = kUnlimitedUses;
// 	tempPSR.isAvailableNow = (have_effect($effect[Everything Looks Yellow]) == 0) && (my_mp() >= 150);
// 	psrArray[i++] = tempPSR;

	// yellow rocket -- cost 250 meat but only 75 turns of Everything Looks Yellow
	tempPSR = new PrioritySkillRecord($skill[none], $item[yellow rocket]);
	tempPSR.meatCost = 250;
	tempPSR.mpCost = 0;
	tempPSR.priority = basePriority;
	tempPSR.usesAvailable = kUnlimitedUses;
	tempPSR.isAvailableNow = (have_effect($effect[Everything Looks Yellow]) == 0);
	psrArray[i++] = tempPSR;

	// Feel Envy
	tempPSR = new PrioritySkillRecord($skill[Feel Envy]);
	tempPSR.theItem = $item[none];
	tempPSR.meatCost = kTurnValue;
	tempPSR.mpCost = 0;
	tempPSR.priority = basePriority;
	tempPSR.usesAvailable = 3 - to_int(get_property("_feelEnvyUsed"));
	tempPSR.isAvailableNow = true;
	psrArray[i++] = tempPSR;

	// Use the Force
	tempPSR = new PrioritySkillRecord($skill[Use the Force]);
	tempPSR.theItem = $item[Fourth of May Cosplay Saber];
	tempPSR.meatCost = 0;
	tempPSR.mpCost = 0;
	tempPSR.priority = basePriority;
	tempPSR.usesAvailable = 5 - to_int(get_property("_saberForceUses"));
	tempPSR.isAvailableNow = !isInCombat || equipped_amount($item[Fourth of May Cosplay Saber]) > 0;
	psrArray[i++] = tempPSR;

	// Shocking Lick
	tempPSR = new PrioritySkillRecord($skill[Shocking Lick]);
	tempPSR.theItem = $item[none];
	tempPSR.meatCost = 0;
	tempPSR.mpCost = 0;
	tempPSR.priority = basePriority;
	tempPSR.usesAvailable = to_int(get_property("shockingLickCharges"));
	tempPSR.isAvailableNow = true;
	psrArray[i++] = tempPSR;

	return psrArray;
}


// Prepare only the recommendation. An item or zero-MP skill never requires
// the old blanket 150-MP restore or unrelated Asdon fuel.
void prepForYellowRay(PrioritySkillRecord selected) {
	if (inCombat() || isEmpty(selected)) return;
	int needed=selected.theSkill==$skill[none] ? 0 : max(selected.mpCost,mp_cost(selected.theSkill));
	if (my_mp()<needed) smmRestoreMP(needed);
	if (selected.theSkill==$skill[Asdon Martin: Missile Launcher] && isAsdonWorkshed())
		ensureAsdonMartinFuel(100);
}

void prepForYellowRay() {
	PrioritySkillRecord [int] excluded;
	prepForYellowRay(skillToUse(yellowRaySkillData(),$location[none],kMaxInt,excluded));
}

PrioritySkillRecord chooseYellowRaySkill(PrioritySkillRecord [] excludedSkills) {
	PrioritySkillRecord selected=skillToUse(yellowRaySkillData(), $location[none], kMaxInt, excludedSkills);
	prepForYellowRay(selected);
	return selected;
}

PrioritySkillRecord chooseYellowRaySkill() {
	PrioritySkillRecord [] excludedSkills;
	return chooseYellowRaySkill(excludedSkills);
}


int yellowRaysAvailable() {
	return skillsAvailable(yellowRaySkillData());
}

boolean canYellowRay() {
// 	PrioritySkillRecord chosenYellowRaySkill = chooseYellowRaySkill();
// 	return chosenYellowRaySkill.usesAvailable > 0 && chosenYellowRaySkill.isAvailableNow;
	return yellowRaysAvailable() > 0;
}

// returns true if we have any yellow ray skills available that don't give the Everything Looks Yellow debuff
// can be used to ensure all free yellow ray skills are used
boolean canYellowRayWithoutSeeingYellow() {
	PrioritySkillRecord [] excludedSkills = {new PrioritySkillRecord($skill[Disintegrate], $item[yellow rocket])};
	PrioritySkillRecord chosenYellowRaySkill = chooseYellowRaySkill(excludedSkills);
	return chosenYellowRaySkill.usesAvailable > 0 && chosenYellowRaySkill.isAvailableNow;
}


boolean canDisintegrate() {
	return have_effect($effect[Everything Looks Yellow]) == 0;
}




// -------------------------------------
// SNEAK UTILITIES -- free force non-combats noncombats NCs
// -------------------------------------

// returns the status of all sneak skills in an array
// cinch and spleen held by another planner owner count as already spent
PriorityRecord [int] sneakSkillData(boolean freePillUsed, string owner, SmmRPResource [string] resources, SmmRPReservation [int] holds) {
	PriorityRecord [int] prArray;
	PriorityRecord tempPR;

	int heldCinch = smmRPReservedForOthers("cinch.points", owner, holds);
	int cinchPossible = cinchPossibleWithFreeRests();
	if (heldCinch > 0) cinchPossible = max(0, cinchPossible - heldCinch);
	boolean cinchFree = heldCinch == 0 || smmRPSpendable("cinch.points", owner, resources, holds) >= smmRPSkillCost($skill[Cincho: Fiesta Exit]);
	int spleenFree = smmRPReservedForOthers("organ.spleen", owner, holds) > 0
		? smmRPSpendable("organ.spleen", owner, resources, holds) : spleenRoom();

	boolean isInCombat = inCombat();
	int basePriority = 3;
	int i = 0;

	// Cincho de Mayo
	tempPR = new PriorityRecord("cast Cincho: Fiesta Exit", "", "");
	tempPR.mpCost = 0;
	tempPR.meatCost = 0;
	tempPR.duration = 0;
	tempPR.priority = basePriority;
	tempPR.usesAvailable = cinchPossible / 60;
	tempPR.isAvailableNow = "_cinchUsed".get_property().to_int() < 40 && cinchFree && !isInCombat; // it's a buff (i.e. noncombat) skill
	prArray[i++] = tempPR;

	// Sneakisol -- Eight Days a Week Pill Keeper
	tempPR = new PriorityRecord("pillkeeper noncombat", "", "");
	tempPR.mpCost = 0;
	tempPR.meatCost = freePillUsed ? spleenValue() * 3 : 0;
	tempPR.duration = 0;
	tempPR.priority = basePriority + (freePillUsed ? 2 : 0);
	tempPR.usesAvailable = spleenFree / 3 + (freePillUsed ? 0 : 1);
	tempPR.isAvailableNow = (!freePillUsed || spleenFree >= 3) && !isInCombat; // it's a buff (i.e. noncombat) skill
	prArray[i++] = tempPR;

	// stench jelly
	tempPR = new PriorityRecord("chew stench jelly", "", "");
	tempPR.mpCost = 0;
	tempPR.meatCost = acquireCost($item[stench jelly]) + spleenValue();
	tempPR.duration = 0;
	tempPR.priority = basePriority + 2;
	tempPR.usesAvailable = spleenFree;
	tempPR.isAvailableNow = spleenFree >= 1 && !isInCombat; // it's a buff (i.e. noncombat) skill
	prArray[i++] = tempPR;

	// Apriling band tuba
	tempPR = new PriorityRecord("aprilband play tuba", "", "");
	tempPR.mpCost = 0;
	tempPR.meatCost = 0;
	tempPR.duration = 0;
	tempPR.priority = basePriority;
	tempPR.usesAvailable = aprilBandTubaUsesAvailable();
	tempPR.isAvailableNow = !isInCombat; // it's a buff (i.e. noncombat) skill
	prArray[i++] = tempPR;

	// McHugeLarge left ski
	tempPR = new PriorityRecord("", "skill McHugeLarge Avalanche", "equip McHugeLarge left ski");
	tempPR.mpCost = 0;
	tempPR.meatCost = 0;
	tempPR.duration = 0;
	tempPR.priority = basePriority;
	tempPR.usesAvailable = mcHugeLargeAvalancheUsesAvailable();
	tempPR.isAvailableNow = equipped_amount($item[McHugeLarge left ski]) > 0 || !isInCombat; // have to cast it in combat
	prArray[i++] = tempPR;

	// Jurassic Parka -- spikolodon tab
	tempPR = new PriorityRecord("", "skill Launch spikolodon spikes", "equip Jurassic Parka");
	tempPR.mpCost = 0;
	tempPR.meatCost = turnValue();
	tempPR.duration = 0;
	tempPR.priority = basePriority;
	tempPR.usesAvailable = spikolodonSpikesAvailable();
	tempPR.isAvailableNow = equipped_amount($item[Jurassic Parka]) > 0 || !isInCombat; // have to cast it in combat
	prArray[i++] = tempPR;

	return prArray;
}


PriorityRecord [int] sneakSkillData() {
	string owner = smmRPOwner();
	SmmRPReservation [int] holds = smmRPReservations();
	return sneakSkillData(freePillKeeperUsed(), owner, smmRPResourcesForHolds(owner, holds), holds);
}


PriorityRecord chooseSneakSkill(int maxPerTurnCost, PriorityRecord [] excludedSkills) {
	return skillToUse(sneakSkillData(), $location[none], maxPerTurnCost, excludedSkills);
}

// maxCost is the max cost of the sneak
PriorityRecord chooseSneakSkill(int maxCost) {
	PriorityRecord [] excludedSkills;
	return chooseSneakSkill(maxCost, excludedSkills);
}


int sneaksAvailable() {
	return skillsAvailable(sneakSkillData());
}

boolean canSneak() {
	return sneaksAvailable() > 0;
}


// -------------------------------------
// POST ADVENTURE PRE ADVENTURE post-adventure pre-adventure
// -------------------------------------


// stow items that we don't want to be auto-used, or which need to be stowed in order to drop
void stowItems() {
	// put in storage items that get auto-used and which we don't want to be auto-used
	put_closet(item_amount($item[funky junk key]), $item[funky junk key]);
	put_closet(item_amount($item[bowling ball]), $item[bowling ball]); // in ronin as well??
	put_closet(item_amount($item[twist of lime]), $item[twist of lime]);
	put_closet(item_amount($item[Swizzler]), $item[Swizzler]);
	put_closet(item_amount($item[thriftshop coupon]), $item[thriftshop coupon]);

	// having none blocks the lucky gold ring from dropping them -- we want the lucky gold ring to drop better items
	if (equipped_amount($item[lucky gold ring]) >= 1) {
    	put_closet(item_amount($item[sand dollar]), $item[sand dollar]);
    	put_closet(item_amount($item[hobo nickel]), $item[hobo nickel]);
    }

	// can't get the superlikely adventure if we have any in our inventory
	put_closet(item_amount($item[Elf Farm Raffle ticket]), $item[Elf Farm Raffle ticket]);

	// having none allows them to drop from the Boxing Daydream
	put_closet(item_amount($item[bauxite beret]), $item[bauxite beret]);
	put_closet(item_amount($item[bauxite boxers]), $item[bauxite boxers]);
	put_closet(item_amount($item[bauxite bow-tie]), $item[bauxite bow-tie]);
	put_closet(item_amount($item[My First Art of War]), $item[My First Art of War]);
	put_closet(item_amount($item[Boxing Day Pass]), $item[Boxing Day Pass]);

	// these get transformed by opening the dungeon
	put_closet(item_amount($item[percent sign]), $item[percent sign]);
	put_closet(item_amount($item[lowercase a]), $item[lowercase a]);
	put_closet(item_amount($item[left parenthesis]), $item[left parenthesis]);
	put_closet(item_amount($item[right parenthesis]), $item[right parenthesis]);
	put_closet(item_amount($item[left bracket]), $item[left bracket]);
	put_closet(item_amount($item[equal sign]), $item[equal sign]);
	put_closet(item_amount($item[dollar sign]), $item[dollar sign]);

    // having none allow them to be dropped in the mer-kin gym NC
    put_closet(item_amount($item[Mer-kin dodgeball]), $item[Mer-kin dodgeball]);
    put_closet(item_amount($item[Mer-kin dragnet]), $item[Mer-kin dragnet]);
    put_closet(item_amount($item[Mer-kin headguard]), $item[Mer-kin headguard]);
    put_closet(item_amount($item[Mer-kin switchblade]), $item[Mer-kin switchblade]);
    put_closet(item_amount($item[Mer-kin thighguard]), $item[Mer-kin thighguard]);

    // make sure we have a skeleton key so we can use it at The Skeleton Store's NC (ring of telling skeletons what to do is worth ~2k meat)
    if (item_amount($item[skeleton key]) == 0)
    	fullAcquire($item[skeleton key], 1, 100);
}



// Leave an already equipped suit alone, and never displace familiar gear or
// switch the active familiar (switching can change its equipment and weight).
familiar stillsuitRecipient(familiar current, item [familiar] equipment) {
	foreach fam, gear in equipment
		if (gear==$item[tiny stillsuit]) return $familiar[none];
	foreach fam in $familiars[Pocket Professor,Grey Goose,Cookbookbat]
		if (fam!=current && (equipment contains fam) && equipment[fam]==$item[none]) return fam;
	foreach fam, gear in equipment
		if (fam!=current && gear==$item[none]) return fam;
	return $familiar[none];
}

void ensureStillsuitEquipped() {
	if (item_amount($item[tiny stillsuit])<1) return;
	familiar recipient=stillsuitRecipient(my_familiar(),my_familiars());
	if (recipient!=$familiar[none] && !equip(recipient,$item[tiny stillsuit]))
		print("Could not put the tiny stillsuit on "+recipient+"; leaving the active familiar alone.","orange");
}

int numberologyUsesRemaining(int learned,int used) {
	return max(0,learned-max(0,used));
}

void collectNumberologyAdventures() {
	if (!have_skill($skill[Calculate the Universe]) || inCombat() || handling_choice()) return;
	int tries=numberologyUsesRemaining(get_property("skillLevel144").to_int(),get_property("_universeCalculated").to_int());
	while (tries>0 && my_adventures()>0 && my_mp()>=max(1,mp_cost($skill[Calculate the Universe])) && (reverse_numberology() contains 69)) {
		int before=get_property("_universeCalculated").to_int();
		if (!cli_execute("numberology 69") || get_property("_universeCalculated").to_int()<=before) return;
		tries-=1;
	}
}

void preAdventureChecks(int checkTurns) {
	assert(!inCombat(), "preAdventureChecks: called while we're in combat");
	assert(my_adventures() > 0, "preAdventureChecks: called with no adventures");

	print("preAdventureChecks: " + checkTurns + " turns in advance", "green");

	check_counters(checkTurns, kAbortOnCounter);
	burnExtraMP();
// 	dressup(); // would be nice, but no way to get it

	// CURSED MAGNIFYING GLASS WARNING
	if (inRonin() && get_property("cursedMagnifyingGlassCount").to_int() >= 13 && !get_property("_smm.VoidMonsterWarningDone").to_boolean() && equipped_amount($item[cursed magnifying glass]) >= 1) {
		if (!smmUtilsConfirm("You're about to adventure with the cursed magnifying glass when a void monster is expected next... Continue?", true))
			abort("user aborted");
		set_property("_smm.VoidMonsterWarningDone", true);
	} else if (get_property("cursedMagnifyingGlassCount").to_int() == 0)
		set_property("_smm.VoidMonsterWarningDone", false);

	// LIL DOCTOR BAG QUEST ITEM
	if (get_property("questDoctorBag") == "started") {
		item docQuestItem = get_property("doctorBagQuestItem").to_item();
		int docQuestNumber = 1; // every Lil' Doctor bag house call asks for one item
		int acquired = fullAcquire(docQuestItem, docQuestNumber);

		assert(item_amount(docQuestItem) >= docQuestNumber, "preAdventureChecks: couldn't get " + docQuestNumber + "X " + docQuestItem + " for a Lil' Doctor bag quest, only got " + acquired);
	}

	// TINY STILLSUIT make sure it's equipped somewhere
	ensureStillsuitEquipped();

	// TELEPORTITIS -- since we have a ring that gets us this debuff whenever we want, we generally want to ensure we don't have it
	if (have_effect($effect[Teleportitis]) > 0 && smmUtilsConfirm("Uneffect Teleportitis?", true))
		ensureNoTeleportitis();

	// ASDON MARTIN fuel
	if (isAsdonWorkshed())
		ensureAsdonMartinFuel(150);

    stowItems();

	// GOALS
	if (count(get_goals()) > 0)
		set_property(kHadGoalsKey, "true");
	else
		set_property(kHadGoalsKey, "false");

    print("preAdventureChecks: done", "green");
}

void preAdventureChecks() {
	preAdventureChecks(0);
}



// does all the bookkeeping and item management that happens after an adventure.
// mostly hiding items in the closet so more of the same can drop or they won't be accidentally used.
// also handles the goal mechanism.
// returns true if we succeeded and there were goals at the start of the adventure and all goals were satisfied in the last adventure
// returns false if we succeeded and not all goals were satisfied
// failures will raise
// only useful outside of combat
boolean postAdventure() {
	assert(!inCombat(), "postAdventure: called while we're still in combat");

	print("postAdventure", "green");
	monster lastMonster = last_monster();
	location lastLocation = my_location();
	int lastChoice = last_choice();
	string pageString;

	// smut orc pervert progress
	if (lastLocation == $location[The Smut Orc Logging Camp]) {
		setSmutOrcPervertProgress(smutOrcPervertProgress() + 1);
		print("setting smutOrcPervertProgress to: " + smutOrcPervertProgress() + ", turns spent in zone: " + $location[The Smut Orc Logging Camp].turns_spent + ", turns in zone for last pervert: " + to_int(get_property(kLastSmutOrcPervertTurnsSpentKey)));
	}
	if (lastMonster == $monster[smut orc pervert]) {
		int lastSmutOrcPervertTurnsSpent = to_int(get_property(kLastSmutOrcPervertTurnsSpentKey));
		print("found Smut Orc Pervert, progress was " + smutOrcPervertProgress() + ", resetting progress to 0 -- turns spent in zone: " + $location[The Smut Orc Logging Camp].turns_spent + ", turns in zone for last pervert: " + lastSmutOrcPervertTurnsSpent, "orange");
		set_property(kLastSmutOrcPervertTurnsSpentKey, $location[The Smut Orc Logging Camp].turns_spent - 1);
		setSmutOrcPervertProgress(0);
	}

	// turtle tamer adventure
	if (my_class() == $class[Turtle Tamer]) {
		if (kTurtleAdventureTurnsKey.get_property() == "" || kTurtleAdventureTurnsKey.get_property().to_int() <= 0)
			kTurtleAdventureTurnsKey.set_property("16");
		kTurtleAdventureTurnsKey.set_property(kTurtleAdventureTurnsKey.get_property().to_int() + 1);
	}

	// sentient ATM progress
	if (lastLocation == $location[The Post-Mall]) {
		setSentientATMProgress(sentientATMProgress() + 1);
		print("setting sentientATMProgress to: " + sentientATMProgress());
	}
	if (lastMonster == $monster[sentient ATM]) {
		print("found sentient ATM, progress was " + sentientATMProgress() + ", resetting progress to 0", "orange");
		setSentientATMProgress(0);
	}

	// bug fix for guyMadeOfBeesDefeated, which isn't always updated
	if (item_amount($item[guy made of bee pollen]) >= 1 && !"guyMadeOfBeesDefeated".get_property().to_boolean()
		&& smmUtilsConfirm("we now have guy made of bee pollen in our inventory but guyMadeOfBeesDefeated is false, set it to true?", true))
		set_property("guyMadeOfBeesDefeated", "true");

	// AFTERCORE
	if (!inRonin() && !inCombat() && !handling_choice()) {
		if (!followMoodBoombox()) print("Boombox did not confirm the farming mood's song; leaving the day running.","orange");
		if (!useZeroLovePotionIfNeeded()) print("Love Potion #0 did not confirm its expected effect; leaving the day running.","orange");
		cli_execute("dreadstopper");

		// Agora progress
		if (lastLocation == $location[The Roman Forum]) {
			setAgoraProgress(agoraProgress() + 1);
			print("setting agoraProgress to: " + agoraProgress());
		}
		if (lastChoice == 979 || lastChoice == 980 || lastChoice == 982 || lastChoice == 983) {
			print("found agora, progress was " + agoraProgress() + ", resetting progress to 0", "orange");
			setAgoraProgress(0);
		}

        stowItems();

		// NUMBEROLOGY -- get +3 adv
		collectNumberologyAdventures();

		// GUZZLR -- make sure we have a gold quest open at all times if possible
		// use the cancel on the platinum quest
		if (questStage("questGuzzlr") < 0 // not started
			&& get_property("_guzzlrPlatinumDeliveries").to_int() == 0 // no platinum deliveries made
			&& !get_property("_guzzlrQuestAbandoned").to_boolean()) // we haven't abandoned a quest yet
			getAndCancelPlatinumGuzzlrQuest();

		// get the gold quest
		if (questStage("questGuzzlr") == -1 // unstarted
			&& get_property("_guzzlrGoldDeliveries").to_int() < 3) {
			if (isRegularClass()) {
				getGoldGuzzlrQuest();
			} else {
				print("skipping Guzzlr quest, we're not a regular class and might get sent to somewhere we can't reach", "orange");
			}
		}

		// COLD MEDICINE cabinet
		if (isColdMedicineWorkshed()) {
			if (canConsultColdMedicineCabinet())
				getColdMedicineCabinetMedication();
			else if (!get_property("_workshedItemUsed").to_boolean() && get_property("_coldMedicineConsults").to_int() >= 5)
				print("we can switch workshed items now, and we're done with the cold medicine cabinet for today", "red");
		}

		// MAYDAY PACKAGE
		if (have_item($item[MayDay&trade; supply package]))
			museumSafeUse($item[MayDay&trade; supply package]);

		// SPACE JELLYFISH
		if (last_choice() == 305 && last_decision() == 3)
			set_property(kSpaceJellyfishDeepSauceCollectedKey, "true");

		// OLIVER'S PLACE milk caps need to be spent
		if (have_item($item[milk cap]) || have_item($item[the Sot's parcel])) {
			if (have_item($item[the Sot's parcel])) {
				visit_url("/place.php?whichplace=speakeasy&action=olivers_sot", false, false);
				cli_execute("refresh inv");
			}
			buy($coinmaster[Fancy Dan the Cocktail Man], 1, $item[Strong, Silent Type]);
			assert(!have_item($item[milk cap]) && !have_item($item[the Sot's parcel]), "still have the milk cap!");
		}

		// CLOSED-CIRCUIT PAY PHONE Rufus quest
		if (questStage("questRufus") == 1) {
			// quest finished, complete it.
			visit_url("/inv_use.php?pwd&which=3&whichitem=11169", true, false);
			pageString = run_choice(1);
			assert(pageString.contains_text("Rufus's shadow lodestone"), "we didn't get the right response, we expect 'Rufus's shadow lodestone' from page " + pageString);
			assert(questStage("questRufus") == -1, "tried to finish the Rufus quest and we got the right result page, but it still isn't completed");
		}
		takeRufusQuestIfNone();

		// JUNE'S CLEAVER -- reset choice adventures when we run out of skips
		if ("_juneCleaverSkips".get_property().to_int() == 5) {
// 			saveAndSetProperty("choiceAdventure1467", "3"); // +5 adv (vs stats) -- same choice as before
			saveAndSetProperty("choiceAdventure1468", "2"); // 5 meat and stats (vs stats)
			saveAndSetProperty("choiceAdventure1469", "2"); // 1500 meat (vs dad's brandy or ml)
			saveAndSetProperty("choiceAdventure1470", "2"); // teacher's pen (vs stats or lame buff)
// 			saveAndSetProperty("choiceAdventure1471", "1"); // savings bond (vs 250 meat or stats) -- same choice as before
			saveAndSetProperty("choiceAdventure1472", (available_amount($item[trampled ticket stub]) > available_amount($item[fire-roasted lake trout]) ? "2" : "1")); // trampled ticket stub or fire-roasted lake trout (vs stats) -- choose the one we have least of
			saveAndSetProperty("choiceAdventure1473", "1"); // gob of wet hair and stats (vs lame buffs)
			saveAndSetProperty("choiceAdventure1474", "2"); // guilty sprout (vs stats)
// 			saveAndSetProperty("choiceAdventure1475", "1"); // mother's necklace (vs stats or random buffs) -- same choice as before

			set_property("_juneCleaverSkips", "6");
		}

	// IN RONIN
	} else if (!inCombat() && !handling_choice()) {
		// FIREWORKS -- ensure we have one rocket of each colour at all times
		if (my_meat() > 5000 && item_amount($item[red rocket]) == 0 && have_effect($effect[Everything Looks Red]) == 0)
			newAcquire($item[red rocket], 1, 250);
		if (my_meat() > 5000 && item_amount($item[blue rocket]) == 0 && have_effect($effect[Everything Looks Blue]) == 0)
			newAcquire($item[blue rocket], 1, 250);
		if (my_meat() > 5000 && item_amount($item[yellow rocket]) == 0 && have_effect($effect[Everything Looks Yellow]) == 0)
			newAcquire($item[yellow rocket], 1, 250);
	}

	// NOTICES
	if (have_effect($effect[Everything Looks Yellow	]) == 0)
		print("Yellow Ray is ready!", "red");
	if (my_adventures() == 0 && !inRonin())
		print("ZERO adventures! Fight an XO monster?", "red");
	if (canConsultColdMedicineCabinet())
		print("cold medicine cabinet is ready", "red");
	if (!inRonin() && isColdMedicineWorkshed() && get_property("_coldMedicineConsults").to_int() >= 5 && !get_property("_workshedItemUsed").to_boolean())
		print("cold medicine cabinet is EMPTY!", "red");
	if (get_property("cursedMagnifyingGlassCount").to_int() >= 13 && get_property("_voidFreeFights").to_int() < 5)
		print("cursed magnifying glass is ready", "red");
	if (have_item($item[MayDay&trade; supply package]))
		print("have MayDay™ supply package", "red");
	if (have_item($item[milk cap]))
		print("have milk cap", "red");

	if (have_item($item[autumn-aton]) && !isOverdrunk()) {
		if (inRonin()) {
			print("Autumn-aton READY!!!!!!!!!!!!", "red");
		} else {
			sendAutumnaton();
			assert(!have_item($item[autumn-aton]), "didn't send autumn-aton!");
		}
	}

	if (("familiarSweat".get_property().to_int() >= 279 && "familiarSweat".get_property().to_int() <= 281) // 10 adv
		|| ("familiarSweat".get_property().to_int() >= 358 && "familiarSweat".get_property().to_int() <= 360) // 11 adv
		|| ("familiarSweat".get_property().to_int() >= 449 && "familiarSweat".get_property().to_int() <= 451) // 12 adv
		|| ("familiarSweat".get_property().to_int() >= 554 && "familiarSweat".get_property().to_int() <= 556) // 13 adv
		|| "familiarSweat".get_property().to_int() >= 672) { // 14 adv -- drink any time we can
		if (my_inebriety() < inebriety_limit())
			drinkStillsuitDistillate();
		else
			print("have enough familiar sweat to drink but no room in our liver!", "red");
	}

	// GOALS and return value: true iff we have satisfied our goals
	boolean rval = false;
	if (to_boolean(get_property(kHadGoalsKey)) && !haveGoals()) {
		print("conditions have been satisfied!", "green");
		set_property(kHadGoalsKey, "false");
		rval = true;
	}

    if (wantToGrindSausageGoblin()) {
        print("grinding sausage goblin", "blue");
    	checkForLastSausageGoblin();
        // grindSausageGoblin();
    }

    return rval;
}



// Adventure using visit_url instead of adventure() -- but also attempts to do all the pre-stuff that adventure() does.
// Post-stuff will have to be done elsewhere... Useful when you want the pre-turn automation of adventure() without the turn
// or post-turn automation
// checkTurns is the number of turns to check ahead for counter expiry, where 0 is next turn
// Returns the text of the page returned by visit_url
// Typically, this will return mid-adventure, so you will need to run_turn() or whatever after this.
string advURL(string aURL, int checkTurns, boolean isPost, boolean urlEncoded) {
	preAdventureChecks(checkTurns);
	logEquipment(true);
	return visit_url(aURL, isPost, urlEncoded);
}

string advURL(string aLocation, boolean isPost, boolean urlEncoded) {
	return advURL(aLocation, 0, isPost, urlEncoded);
}

string advURL(string aLocation) {
	return advURL(aLocation, 0, false, false);
}

string advURL(location aLocation, int checkTurns, boolean isPost, boolean urlEncoded) {
	notesForLocation(aLocation);
	return advURL(to_url(aLocation), checkTurns, isPost, urlEncoded);
}

string advURL(location aLocation, int checkTurns) {
	return advURL(to_url(aLocation), checkTurns, false, false);
}

string advURL(location aLocation) {
	return advURL(aLocation, 0);
}



// -------------------------------------
// THINGS THAT SPEND TURNS AND REQUIRE postAdventure()
// -------------------------------------


// returns money spent
int daycareRecruit() {
	int startingMeat = my_meat();
	print("daycareRecruit, starting meat: " + startingMeat, "green");

	preAdventureChecks(0); // takes money, not turns
	visit_url("/place.php?whichplace=town_wrong&action=townwrong_boxingdaycare", true, false);
	visit_url("/choice.php?pwd&whichchoice=1334&option=3", true, false);
	visit_url("/choice.php?pwd&whichchoice=1336&option=1", true, false);
	visit_url("/main.php", true, false);
	postAdventure();

	return startingMeat - my_meat();
}


boolean daycareSpar() {
	print("daycareSpar", "green");
	int startingPVPFights = pvp_attacks_left();

	preAdventureChecks(0);
	visit_url("/place.php?whichplace=town_wrong&action=townwrong_boxingdaycare", true, false);
	visit_url("/choice.php?pwd&whichchoice=1334&option=3", true, false);
	visit_url("/choice.php?pwd&whichchoice=1336&option=4", true, false);
	visit_url("/main.php", true, false);
	postAdventure();

	return pvp_attacks_left() > startingPVPFights;
}


void daycareScavenge() {
	print("daycareScavenge", "green");

	preAdventureChecks(3); // spending up to 3 turns, so do check manually
	advURL("/place.php?whichplace=town_wrong&action=townwrong_boxingdaycare", 1, true, false);
	run_choice(3);
	run_choice(2);
	visit_url("/main.php", true, false);
	postAdventure();
	//visit_url("/choice.php?pwd&whichchoice=1334&option=3", true, false);
	//visit_url("/choice.php?pwd&whichchoice=1336&option=2", true, false);
}

void burnScavengeDaycare(int turnsToSpend) {
	print("burnScavengeDaycare: " + turnsToSpend + " turns", "green");

	int daycareGymScavenges = to_int(get_property("_daycareGymScavenges"));
	int nextScavengeTurnCost = min(daycareGymScavenges, 3);

	while (turnsToSpend >= nextScavengeTurnCost) {
		print("scavenging...");
		daycareScavenge();
		turnsToSpend -= nextScavengeTurnCost;
		daycareGymScavenges = to_int(get_property("_daycareGymScavenges"));
		nextScavengeTurnCost = min(daycareGymScavenges, 3);
	}
}



// enter combat with the given monster via the combat lover's locket
string cllGetToFight(monster fightMon) {
	assert(cllNumMonstersFought() < 3, "not enough combat lover's locket fights");
	assert(!cllHasFought(fightMon), "we already fought that monster");

	advURL("/inventory.php?reminisce=1");
	return visit_url("/choice.php?whichchoice=1463&pwd&option=1&mid=" + fightMon.to_int(), true, false);
}

// Compatibility with scripts written before the restored Mac utility API.
int amountAtRank(int rank, int [int, string] collection) { return amountAtRank(collection, rank); }
string nameAtRank(int rank, int [int, string] collection) { return nameAtRank(collection, rank); }
int monsterItemMeatValue(monster mob, float bonus) { return monsterItemMeatValue(mob, false, bonus); }
int monsterCurrentItemMeatValue(monster mob) { return monsterCurrentItemMeatValue(mob, false); }
int monsterTotalMeatValue(monster mob, float items, float meat) { return monsterTotalMeatValue(mob, false, items, meat); }
int monsterCurrentTotalMeatValue(monster mob) { return monsterCurrentTotalMeatValue(mob, false); }
int locationCurrentMeatValue(location loc) { return locationCurrentMeatValue(loc, false); }

SmmRPBanishSource [string] smmBanishSources(SmmRPBanishPrice [skill] prices) {
 SmmRPBanishSource [string] sources;
 if (my_id()<1) return sources;
 foreach i, available in banishSkillData(true,my_location(),kMaxInt) {
  skill sk=available.theSkill;
  if (!available.isAvailableNow || available.usesAvailable<1 || !(prices contains sk) || !prices[sk].valued
      || !have_skill(sk) || (available.theItem!=$item[none] && equipped_amount(available.theItem)<1)
      || (available.theFamiliar!=$familiar[none] && available.theFamiliar!=my_familiar())) continue;
  string name=smmRPBanisherName(sk); string permission=smmRPBanishSlot(sk);
  if (permission=="" || banisher_type(name)!="monster") continue;
  // Exclude unmodeled preparatory consumption and recharge sources. Only
  // currently mapped charges or native fuel/fury have a physical forecast.
  if (smmRPSkillResource(sk)=="" && sk!=$skill[Batter Up!] && sk!=$skill[Asdon Martin: Spring-Loaded Front Bumper]) continue;
  int duration=banisher_duration(name);
  if (duration<1) {
   if (banisher_reset(name)=="rollover" || banisher_reset(name)=="avatar" || banisher_reset(name)=="never") duration=-1;
   else continue;
  }
  if (duration==0 || duration< -1) continue;
  SmmRPBanishSource source;
  source.cast=sk; source.duration=duration; source.casts=min(10000,available.usesAvailable); source.available=true;
  source.per_cast=prices[sk].per_cast; source.displaced=prices[sk].displaced; source.costs=smmRPSkillCosts(sk);
  sources[sk.to_int().to_string()]=source;
 }
 return sources;
}

SmmBTSource smmBTNativeSource(skill sk) {
 SmmBTSource source;
 string name=smmRPBanisherName(sk);
 source.duration=banisher_duration(name); source.queue=banisher_queue_size(name);
 source.phylum=banisher_type(name)=="phylum"; source.permission=smmRPBanishSlot(sk); source.free=banisher_is_turn_free(name);
 source.wait_for_expiry=sk==$skill[Asdon Martin: Spring-Loaded Front Bumper];
 string reset=banisher_reset(name);
 source.known=source.queue>0 && source.permission!="" && (source.duration>0 || (source.duration== -1 && (reset=="rollover" || reset=="avatar" || reset=="never")))
     && (reset=="turn" || reset=="turn_rollover" || reset=="rollover" || reset=="avatar" || reset=="never");
 return source;
}

record SmmRPNativeMPState { boolean active; int maxmp; boolean bat; boolean oscus; boolean nuns; boolean battery; boolean chill; boolean pyec; boolean latte; int sausages; boolean rest; int restmp; boolean sweat; };

// Guaranteed MP from one free rest, from KoLmafia r29508's own model.
// RestoresDatabase.getMPMin("Free rests") is KoLCharacter.getRestingMP():
// int(Base Resting MP), scaled by (100+Resting MP Percent)/100 when nonzero,
// plus int(Bonus Resting MP). The current dwelling's modifiers are part of
// that total. The rest command prefers the Chateau and then the Distant Woods
// Getaway tent, which MPRestoreItemList.updateManaRestored credits at 125 MP.
// For the tent that is an average: logged tent rests roll 100-150 MP (#113).
// Credit no more than the dwelling's own Base Resting MP (modifiers.txt), the
// native total and 100, so whichever destination rests meets the promise.
// Variable bonuses, beds and percent boosts are never credited. A dwelling
// without base MP, or out-of-range inputs, grant nothing.
int smmRPFreeRestMP(float dwellingBase,float totalBase,float percent,float bonus) {
 if (!(dwellingBase>=-1000000.0 && dwellingBase<=1000000.0) || !(totalBase>=-1000000.0 && totalBase<=1000000.0)
     || !(percent>=-1000000.0 && percent<=1000000.0) || !(bonus>=-1000000.0 && bonus<=1000000.0)) return 0;
 int dwelling=truncate(dwellingBase);
 if (dwelling<1) return 0;
 int native=truncate(totalBase);
 if (percent!=0) native=truncate(native*(percent+100.0)/100.0);
 native+=truncate(bonus);
 return max(0,min(100,min(dwelling,native)));
}

SmmRPPreparation smmRPMPPreparation(string description,string pool,int quantity,int restored,int order,int maxmp,float price,SmmRPResource [string] resources) {
 SmmRPPreparation preparation;
 preparation.description=description; preparation.order=order; preparation.known=true; preparation.opportunity=quantity*price;
 preparation.costs[pool]=quantity; preparation.gains["mp.current"]=quantity*restored; preparation.caps["mp.current"]=maxmp;
 if ((resources contains "route.mp") && resources["route.mp"].known) {
  // Derived future allowances obey the same capacity bound as supplied pools.
  int cap=max(0,min(1000000000,maxmp-resources["mp.current"].remaining+resources["route.mp"].remaining));
  if (cap>0) { preparation.gains["route.mp"]=quantity*restored; preparation.caps["route.mp"]=cap; }
 }
 return preparation;
}

SmmRPPreparation [string] smmRPNativePreparations(SmmRPResource [string] resources,SmmRPPrepPrice [string] prices,string owner,SmmRPReservation [int] holds,SmmRPNativeMPState state) {
 SmmRPPreparation [string] result;
 if (!state.active || state.maxmp<1 || !resources["mp.current"].known || resources["mp.current"].remaining>=state.maxmp) return result;
 if (state.bat && (prices contains "bat.rest") && prices["bat.rest"].known
     && prices["bat.rest"].opportunity>=0 && prices["bat.rest"].opportunity<=1000000000.0) {
  int uses=min(11,smmRPSpendable("bat.rest",owner,resources,holds));
  if (uses>0) for quantity from 1 to uses if (quantity*prices["bat.rest"].opportunity<=1000000000.0)
   result["bat-rest."+quantity]=smmRPMPPreparation(quantity+" already-equipped bat-wing rests before the block","bat.rest",quantity,1000,0,state.maxmp,prices["bat.rest"].opportunity,resources);
 }
 if (state.nuns && (prices contains "mp.nuns") && prices["mp.nuns"].known
     && prices["mp.nuns"].opportunity>=0 && prices["mp.nuns"].opportunity<=1000000000.0) {
  int visits=min(3,smmRPSpendable("mp.nuns",owner,resources,holds));
  if (visits>0) for quantity from 1 to visits if (quantity*prices["mp.nuns"].opportunity<=1000000000.0)
   result["nuns-visit."+quantity]=smmRPMPPreparation(quantity+" available fratboy nuns visits before the block","mp.nuns",quantity,1000,1,state.maxmp,prices["mp.nuns"].opportunity,resources);
 }
 if (state.oscus && (prices contains "mp.oscus") && prices["mp.oscus"].known
     && prices["mp.oscus"].opportunity>=0 && prices["mp.oscus"].opportunity<=1000000000.0
     && smmRPSpendable("mp.oscus",owner,resources,holds)>0)
  // Feasibility needs a guaranteed restore, not Mafia's 250-MP average.
  result["oscus-soda"]=smmRPMPPreparation("Use the already-owned Oscus soda before the block","mp.oscus",1,200,2,state.maxmp,prices["mp.oscus"].opportunity,resources);
 if (state.battery && (prices contains "mp.battery") && prices["mp.battery"].known
     && prices["mp.battery"].opportunity>=0 && prices["mp.battery"].opportunity<=1000000000.0
     && smmRPSpendable("mp.battery",owner,resources,holds)>0)
  result["eternal-battery"]=smmRPMPPreparation("Use the already-owned eternal car battery before the block","mp.battery",1,45,3,state.maxmp,prices["mp.battery"].opportunity,resources);
 if (state.chill && (prices contains "mp.chill") && prices["mp.chill"].known
     && prices["mp.chill"].opportunity>=0 && prices["mp.chill"].opportunity<=1000000000.0
     && smmRPSpendable("mp.chill",owner,resources,holds)>0)
  // The supplied preparation model bounds each gain at one million. A larger
  // native full restore can safely promise that lower bound without making
  // the other preparations invalid or relaxing the model's numeric limits.
  result["license-to-chill"]=smmRPMPPreparation("Use the already-owned License to Chill before the block","mp.chill",1,min(state.maxmp,1000000),4,state.maxmp,prices["mp.chill"].opportunity,resources);
 if (state.pyec && (prices contains "mp.pyec") && prices["mp.pyec"].known
     && prices["mp.pyec"].opportunity>=0 && prices["mp.pyec"].opportunity<=1000000000.0
     && smmRPSpendable("mp.pyec",owner,resources,holds)>0)
  // Price the daily multi-benefit charge's timing, including effect extension
  // and zap reset. Only the capped MP restore is credited to this forecast.
  result["express-card"]=smmRPMPPreparation("Use the inventory-owned Express Card before the block","mp.pyec",1,min(state.maxmp,1000000),5,state.maxmp,prices["mp.pyec"].opportunity,resources);
 if (state.latte && state.maxmp>=2 && (prices contains "mp.latte") && prices["mp.latte"].known
     && prices["mp.latte"].opportunity>=0 && prices["mp.latte"].opportunity<=1000000000.0
     && smmRPSpendable("mp.latte",owner,resources,holds)>0)
  // Mafia's restores.txt gives Gulp Latte exactly [MP/2]. Integer halving
  // rounds down, so the guaranteed gain never exceeds the native restore.
  // Only the capped MP is credited: no HP, refill or mug swap is modeled.
  result["gulp-latte"]=smmRPMPPreparation("Gulp the already-equipped latte in a fight before the block","mp.latte",1,min(state.maxmp/2,1000000),7,state.maxmp,prices["mp.latte"].opportunity,resources);
 if (state.sausages>0 && (prices contains "food.sausage") && prices["food.sausage"].known
     && prices["food.sausage"].opportunity>=0 && prices["food.sausage"].opportunity<=1000000000.0) {
  // KoLmafia restores.txt: each zero-fullness magical sausage restores exactly
  // 999 MP. Eat only finished inventory stock (no casings, paste or crafting),
  // bounded by the shared 23/day allowance and the count that reaches max MP.
  int restored=min(999,state.maxmp);
  int needed=ceil((state.maxmp-resources["mp.current"].remaining).to_float()/restored);
  int eats=min(min(23,needed),min(state.sausages,smmRPSpendable("food.sausage",owner,resources,holds)));
  if (eats>0) for quantity from 1 to eats if (quantity*prices["food.sausage"].opportunity<=1000000000.0)
   result["magical-sausage."+quantity]=smmRPMPPreparation(quantity+" inventory-owned magical sausage"+(quantity==1 ? "" : "s")+" before the block","food.sausage",quantity,restored,6,state.maxmp,prices["food.sausage"].opportunity,resources);
 }
 // Free rests share the rest.free pool with the Cinch refill guard, so its
 // holds apply here. Bat-wing rests keep their own bat.rest stage above.
 // At most ten quantities keep the staged model's choice bound small.
 if (state.rest && state.restmp>=1 && state.restmp<=100 && (prices contains "rest.free") && prices["rest.free"].known
     && prices["rest.free"].opportunity>=0 && prices["rest.free"].opportunity<=1000000000.0) {
  int rests=min(10,smmRPSpendable("rest.free",owner,resources,holds));
  if (rests>0) for quantity from 1 to rests if (quantity*prices["rest.free"].opportunity<=1000000000.0)
   result["free-rest."+quantity]=smmRPMPPreparation(quantity+" free rest"+(quantity==1 ? "" : "s")+" before the block","rest.free",quantity,min(state.restmp,state.maxmp),8,state.maxmp,prices["rest.free"].opportunity,resources);
 }
 // Sip Some Sweat (skill 7420) restores a fixed 50 MP for 5% sweat per cast.
 // KoLmafia r29508 has no restore entry or fixed cost for it (it parses the
 // cost from "You get N% less Sweaty."), so the amount follows the KoL wiki
 // Data:Sip Some Sweat page (revision 783723: "Restore 50 MP", cost 5 Sweat)
 // as approved on #106. Casts charge the shared sweat.points balance, priced
 // per sweat point like Sweat Out Some Booze's 25-point cost. At most twenty
 // casts (100 sweat), and no more than the casts that reach max MP.
 if (state.sweat && (prices contains "sweat.points") && prices["sweat.points"].known
     && prices["sweat.points"].opportunity>=0 && prices["sweat.points"].opportunity<=1000000000.0) {
  int restored=min(50,state.maxmp);
  int needed=ceil((state.maxmp-resources["mp.current"].remaining).to_float()/restored);
  int sips=min(min(20,needed),smmRPSpendable("sweat.points",owner,resources,holds)/5);
  // Price each cast at its five sweat points, then charge those points. The
  // bound check uses the same product the preparation stores as opportunity.
  float castPrice=5*prices["sweat.points"].opportunity;
  if (sips>0) for quantity from 1 to sips if (quantity*castPrice<=1000000000.0) {
   SmmRPPreparation sip=smmRPMPPreparation(quantity+" Sip Some Sweat cast"+(quantity==1 ? "" : "s")+" from the equipped sweatpants before the block","sweat.points",quantity,restored,9,state.maxmp,castPrice,resources);
   sip.costs["sweat.points"]=quantity*5;
   result["sip-sweat."+quantity]=sip;
  }
 }
 return result;
}

SmmRPPreparation [string] smmRPNativePreparations(SmmRPResource [string] resources,SmmRPPrepPrice [string] prices,string owner,SmmRPReservation [int] holds) {
 SmmRPNativeMPState state;
 state.active=my_id()>0 && can_interact(); state.maxmp=my_maxmp();
 state.bat=equipped_item($slot[back])==$item[bat wings] && have_skill($skill[Rest upside down]);
 state.oscus=item_amount($item[Oscus's neverending soda])>0;
 state.battery=item_amount($item[eternal car battery])>0;
 state.chill=item_amount($item[License to Chill])>0;
 state.pyec=item_amount($item[Platinum Yendorian Express Card])>0 && is_unrestricted($item[Platinum Yendorian Express Card]);
 state.nuns=smmRPOwns("nuns","");
 // Gulp Latte is a combat skill of the equipped mug; owned-but-unequipped
 // mugs would need an unpriced equipment switch, so they are not credited.
 state.latte=equipped_amount($item[latte lovers member's mug])>0 && is_unrestricted($item[latte lovers member's mug]) && have_skill($skill[Gulp Latte]);
 // Out-of-ronin path characters can interact yet be unable to eat any food, or
 // be barred from this one by path diet rules (Jarlsberg, Zombie Slayer, Dark
 // Gyffte, 11 Things). Credit sausages only outside any challenge path.
 state.sausages=my_path()==$path[none] && can_eat() && is_unrestricted($item[magical sausage]) ? item_amount($item[magical sausage]) : 0;
 // Challenge paths without a campground rest elsewhere or at unknown amounts.
 state.rest=my_path()==$path[none] && (limit_mode()=="" || limit_mode()=="none");
 state.restmp=smmRPFreeRestMP(numeric_modifier(get_dwelling(),"Base Resting MP"),numeric_modifier("Base Resting MP"),
     numeric_modifier("Resting MP Percent"),numeric_modifier("Bonus Resting MP"));
 // Sip Some Sweat is a conditional skill of equipped sweatpants only. Limit
 // modes (Spelunky, Batfellow and others) replace the usual skills.
 state.sweat=(limit_mode()=="" || limit_mode()=="none") && equipped_amount($item[designer sweatpants])>0 && is_unrestricted($item[designer sweatpants]) && have_skill($skill[Sip Some Sweat]);
 return smmRPNativePreparations(resources,prices,owner,holds,state);
}
