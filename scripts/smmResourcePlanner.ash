// Shared budgets and bounded optimal allocation. No imports or game actions.
// Values are incremental to the caller's baseline, not gross monster income.
string __smm_resource_planner_version = "1.0";
string smmRPResourceKey(string resource);

record SmmRPResource {
    string label;
    int remaining;
    boolean known;
    string reason;
};

record SmmRPAction {
    string description;
    int limit;
    boolean eligible;
    string unavailable_reason;
    boolean valued;
    float direct_meat;
    float loot_value;
    float adventure_delta;
    float avoided_cost;
    float input_cost;
    float displaced_value;
    float future_cost;
    string goal;
    int missing;
    float collection_value;
    int [string] costs;
    // Mutually exclusive configuration across this planning block, e.g. workshed.
    // Do not use this for a familiar that can change between encounters.
    string choice_group;
    string choice;
    // Why the target itself can never be used, naming it; "" for an ordinary action.
    string refused;
};

record SmmRPContext {
    string owner;
    float turn_value;
    boolean collection;
    int collection_budget;
    int node_limit;
};

record SmmRPReservation {
    string resource;
    string owner;
    int units;
};

record SmmRPPlan {
    int [string] quantity;
    string [string] reason;
    float economic_value;
    float objective_value;
    int nodes;
    boolean optimal;
    boolean valid;
    string error;
    string fingerprint;
    boolean feasible;
};

record SmmRPLease {
    string owner;
    string epoch;
    string previous_owner;
    SmmRPResource [string] before;
    int [string] observed;
};

record SmmRPLootEstimate {
    float value;
    boolean complete;
    string reason;
};

boolean smmRPIdentifier(string id) {
    return create_matcher("^[a-zA-Z0-9_.:-]+$", id).find();
}

float smmRPEconomicValue(SmmRPAction action, SmmRPContext context) {
    return action.direct_meat + action.loot_value + action.adventure_delta * context.turn_value
        + action.avoided_cost - action.input_cost - action.displaced_value - action.future_cost;
}

SmmRPAction smmRPNewAction(string description, int limit, float incremental_meat) {
    SmmRPAction action;
    action.description = description;
    action.limit = limit;
    action.eligible = true;
    action.valued = true;
    action.direct_meat = incremental_meat;
    return action;
}

SmmRPAction smmRPCloneAction(SmmRPAction source) {
    SmmRPAction a;
    a.description=source.description; a.limit=source.limit; a.eligible=source.eligible;
    a.unavailable_reason=source.unavailable_reason; a.valued=source.valued;
    a.direct_meat=source.direct_meat; a.loot_value=source.loot_value;
    a.adventure_delta=source.adventure_delta; a.avoided_cost=source.avoided_cost;
    a.input_cost=source.input_cost; a.displaced_value=source.displaced_value;
    a.future_cost=source.future_cost; a.goal=source.goal; a.missing=source.missing;
    a.collection_value=source.collection_value; a.choice_group=source.choice_group; a.choice=source.choice;
    a.refused=source.refused;
    foreach resource, cost in source.costs a.costs[resource]=cost;
    return a;
}

// The game day as yyyyMMdd. today_to_string() is this computer's date, which
// changes at local midnight in the middle of a KoL day. This is the Arizona
// date of the last minute before the next rollover (rollover is 20:30 Arizona
// time), so the key stays the same from one rollover to the next and is the
// same on every computer. Logged out (no rollover known) it falls back to
// today_to_string().
string smmGameDate(int nextRollover) {
    if (nextRollover <= 0) return today_to_string();
    int arizona = nextRollover - 60 - 7 * 3600; // Arizona has no daylight saving
    // timestamp_to_date formats in this computer's zone; undo its offset.
    string zone = timestamp_to_date(arizona * 1000, "Z"); // for example -0800
    int offset = (zone.substring(1, 3).to_int() * 3600 + zone.substring(3, 5).to_int() * 60) * (zone.char_at(0) == "-" ? -1 : 1);
    return timestamp_to_date((arizona - offset) * 1000, "yyyyMMdd");
}

string smmGameDate() {
    return smmGameDate(rollover());
}

string smmRPEpoch() {
    return smmGameDate() + ":" + my_ascensions();
}

// Test seam: logged out, KoLmafia keeps no user preferences, so fixtures hold
// the ledger here instead.
boolean smmRPLedgerTestMode;
string smmRPLedgerTestText;

// Explicit epoch avoids depending on Mafia's handling of unknown _ properties.
SmmRPReservation [int] smmRPReservations() {
    SmmRPReservation [int] result;
    if (!smmRPLedgerTestMode && get_property("smmPlanner.reservationEpoch") != smmRPEpoch()) return result;
    string text = smmRPLedgerTestMode ? smmRPLedgerTestText : get_property("smmPlanner.reservations");
    if (text == "") return result;
    foreach i, line in split_string(text, ";") {
        string [int] fields = split_string(line, ",");
        if (count(fields) != 3 || !smmRPIdentifier(fields[0]) || !smmRPIdentifier(fields[1])
            || !create_matcher("^[0-9]+$", fields[2]).find())
            abort("Invalid smmPlanner reservation ledger; use resources clear to repair it.");
        int units = fields[2].to_int();
        if (units < 0) abort("Overflow in smmPlanner reservation ledger.");
        result[count(result)] = new SmmRPReservation(fields[0], fields[1], units);
    }
    return result;
}

void smmRPSaveReservations(SmmRPReservation [int] entries) {
    string text;
    foreach i, entry in entries {
        if (entry.units <= 0) continue;
        if (text != "") text += ";";
        text += entry.resource + "," + entry.owner + "," + entry.units;
    }
    if (smmRPLedgerTestMode) { smmRPLedgerTestText = text; return; }
    set_property("smmPlanner.reservations", text);
    set_property("smmPlanner.reservationEpoch", smmRPEpoch());
}

int smmRPReservedForOthers(string resource, string owner, SmmRPReservation [int] entries) {
    int result;
    string key=smmRPResourceKey(resource);
    foreach i, entry in entries
        if (smmRPResourceKey(entry.resource) == key && entry.owner != owner) {
            if (entry.units > 1000000000 - result) return 1000000000;
            result += entry.units;
        }
    return result;
}

int smmRPSpendable(string resource, string owner, SmmRPResource [string] resources,
                   SmmRPReservation [int] entries) {
    string key=smmRPResourceKey(resource);
    if (!key.starts_with("banish.slot.")) {
        if (!(resources contains resource) || !resources[resource].known) return 0;
        return max(0,resources[resource].remaining-smmRPReservedForOthers(resource,owner,entries));
    }
    // Aliases describe one physical permission; disagreement cannot add capacity.
    int remaining;
    boolean found;
    foreach id, pool in resources if (smmRPResourceKey(id)==key) {
        if (!pool.known) return 0;
        remaining=found ? min(remaining,pool.remaining) : pool.remaining;
        found=true;
    }
    if (!found) return 0;
    return max(0,remaining-smmRPReservedForOthers(key,owner,entries));
}

// Pure snapshots: never refresh, pull, acquire, maximize or query the Mall here.
boolean smmRPOwns(string kind, string name) {
    if (!can_interact()) return false; // initial scope is unrestricted aftercore
    if (kind == "aftercore") return true;
    if (kind == "nuns") return (limit_mode()=="" || limit_mode()=="none") && get_property("sidequestNunsCompleted")=="fratboy";
    if (kind == "item") {
        item it = to_item(name);
        return it != $item[none] && is_unrestricted(it) && available_amount(it) > 0;
    }
    if (kind == "familiar") {
        familiar fam = to_familiar(name);
        return fam != $familiar[none] && is_unrestricted(fam) && have_familiar(fam);
    }
    if (kind == "skill") {
        skill sk = to_skill(name);
        return sk != $skill[none] && have_skill(sk);
    }
    if (kind == "workshed") return get_workshed() == to_item(name);
    if (kind == "campground") return get_campground() contains to_item(name);
    if (kind == "clan") return available_amount($item[Clan VIP Lounge key])>0 && get_clan_lounge()[to_item(name)]>0;
    return false;
}

// ASH ints are signed 64-bit values. to_int() returns zero on positive overflow,
// so validate the significant digits before conversion can invent a fresh day.
boolean smmRPValidNativeCounter(string raw) {
    matcher number=create_matcher("^0*([0-9]{1,19})\\z",raw);
    if (!number.find()) return false;
    string digits=number.group(1);
    if (digits.length()<19) return true;
    int prefix=digits.substring(0,18).to_int();
    return prefix<922337203685477580 || (prefix==922337203685477580 && digits.substring(18).to_int()<=7);
}

// Supplied-value seam keeps native preference parsing testable while logged out.
SmmRPResource smmRPPropertyResource(string label, string property, int capacity,
                                  string mode, boolean propertyKnown, string raw) {
    SmmRPResource pool;
    pool.label = label;
    pool.known = propertyKnown;
    if (!pool.known) pool.reason = "unknown Mafia property " + property;
    else {
        boolean valid = mode == "boolean" ? (raw == "true" || raw == "false")
            : smmRPValidNativeCounter(raw);
        if (!valid) {
            pool.known = false;
            pool.reason = "invalid value for " + property;
        } else {
            int used = mode == "boolean" ? (raw.to_boolean() ? 1 : 0) : raw.to_int();
            if (used < 0) { pool.known = false; pool.reason = "overflow in " + property; }
            else pool.remaining = mode == "balance" ? used : max(0, capacity - used);
        }
    }
    return pool;
}

void smmRPPool(SmmRPResource [string] pools, string id, string label, string property,
               int capacity, string mode, string kind, string source) {
    SmmRPResource pool=smmRPPropertyResource(label,property,capacity,mode,
        property_exists(property),get_property(property));
    if (!smmRPOwns(kind, source)) {
        pool.remaining = 0;
        pool.reason = "source unavailable in unrestricted aftercore: " + source;
    }
    pools[id] = pool;
}

// Supplied snapshot seam: a missing/invalid daily count cannot grant fresh uses.
SmmRPResource smmRPSausageResource(boolean active, boolean countKnown, string used) {
    SmmRPResource pool; pool.label="Magical sausage daily uses";
    if (!active) { pool.reason="no active character"; return pool; }
    if (!countKnown) { pool.reason="unknown Mafia property _sausagesEaten"; return pool; }
    // Native counts are bounded by the 23-use daily limit. Validate before
    // conversion so malformed or overflowing text cannot become zero uses.
    if (!create_matcher("^[0-9]{1,2}\\z",used).find() || used.to_int()>23) {
        pool.reason="invalid value for _sausagesEaten"; return pool;
    }
    pool.known=true; pool.remaining=23-used.to_int();
    return pool;
}

// Supplied snapshot seam: daily-flag parsing and physical ownership stay pure.
SmmRPResource smmRPExpressCardResource(boolean active, boolean inventoryOwned, boolean flagKnown, string flag) {
    SmmRPResource pool; pool.label="Express Card daily charge";
    pool.known=flagKnown && (flag=="true" || flag=="false");
    if (!pool.known) pool.reason=flagKnown ? "invalid value for expressCardUsed" : "unknown Mafia property expressCardUsed";
    else if (!active || !inventoryOwned) pool.reason="inventory-owned Express Card unavailable in unrestricted aftercore";
    else if (flag=="false") pool.remaining=1;
    return pool;
}

string smmRPBanisherName(skill sk) {
    if (sk.to_int()==7587) return "Heartstone %banish";
    switch (sk.to_string()) {
    case "Show them your ring": return "mafia middle finger ring";
    case "Asdon Martin: Spring-Loaded Front Bumper": return "Spring-Loaded Front Bumper";
    case "%fn, Release the Patriotic Screech!": return "Patriotic Screech";
    case "Sea *dent: Throw a Lightning Bolt": return "Sea *dent";
    case "Use the Force": return "Saber Force";
    }
    return sk.to_string();
}

skill [int] smmRPBanisherSkills() {
    skill [int] skills={$skill[Batter Up!],$skill[KGB tranquilizer dart],$skill[Throw Latte on Opponent],$skill[Reflex Hammer],
        $skill[Show Your Boring Familiar Pictures],$skill[Show them your ring],$skill[Asdon Martin: Spring-Loaded Front Bumper],
        $skill[Snokebomb],$skill[Feel Hatred],$skill[Breathe Out],$skill[Bowl a Curveball],$skill[%fn\, Release the Patriotic Screech!],
        $skill[Spring Kick],$skill[licorice rope],$skill[Sea *dent: Throw a Lightning Bolt],$skill[Banishing Shout],$skill[Howl of the Alpha]};
    return skills;
}

string smmRPBanishSlot(skill sk) {
    return banisher_queue_size(smmRPBanisherName(sk))>0 ? "banish.slot."+sk.to_int() : "";
}

// Compatibility names for the one reusable native-source overwrite permission.
// Queue positions are not independent: a later cast can evict an earlier target.
string [string] kSmmRPBanishPools = {
    "Snokebomb": "banish.snokebomb",
    "Feel Hatred": "banish.hatred",
    "Reflex Hammer": "banish.hammer",
    "KGB tranquilizer dart": "banish.kgb",
    "Throw Latte on Opponent": "banish.latte",
    "Breathe Out": "banish.breathe",
    "Bowl a Curveball": "banish.curveball",
    "Spring Kick": "banish.springkick",
    "Batter Up!": "banish.batter",
    "Asdon Martin: Spring-Loaded Front Bumper": "banish.bumper",
    "Show Your Boring Familiar Pictures": "banish.scrapbook",
    "Beancannon": "banish.beancannon",
    "Banishing Shout": "banish.shout",
    "Howl of the Alpha": "banish.howl",
    "Monkey Slap": "banish.monkeyslap",
    "Sea *dent: Throw a Lightning Bolt": "banish.lightning",
    "Use the Force": "banish.saber",
    "Punch Out your Foe": "banish.punchout",
    "System Sweep": "banish.sweep",
    "Baleful Howl": "banish.baleful"
};
int [string] kSmmRPBanishQueue = {"Beancannon": 5, "Banishing Shout": 3, "Howl of the Alpha": 3};

string smmRPBanishPool(skill sk) {
    if (sk == $skill[none]) return "";
    if (sk.to_int() == 7587) return "banish.heartstone"; // its name follows the Heartstone words
    foreach name, pool in kSmmRPBanishPools if (to_skill(name) == sk) return pool;
    return "";
}

int smmRPBanishQueue(string name) { return (kSmmRPBanishQueue contains name) ? kSmmRPBanishQueue[name] : 1; }

string smmRPResourceKey(string resource) {
    if (!resource.starts_with("banish.") || resource.starts_with("banish.slot.")) return resource;
    if (resource=="banish.heartstone") return "banish.slot.7587";
    foreach name, pool in kSmmRPBanishPools if (resource==pool) {
        string canonical=smmRPBanishSlot(to_skill(name));
        return canonical=="" ? resource : canonical;
    }
    return resource;
}

void smmRPBanishSlots(SmmRPResource [string] p,boolean active,boolean aftercore) {
    foreach name, pool in kSmmRPBanishPools {
        string canonical=smmRPBanishSlot(to_skill(name));
        // Permission protects an existing native record, including after the
        // granting item is unequipped. Cast eligibility is checked separately.
        boolean permission=active && aftercore && canonical!="";
        string reason=!active ? "no active character" : permission ? "" : "native overwrite permission unavailable";
        p[pool]=new SmmRPResource(name+" banish overwrite permission",permission ? 1 : 0,active,reason);
        if (canonical!="") p[canonical]=new SmmRPResource(name+" banish overwrite permission",permission ? 1 : 0,active,reason);
    }
    string heart=smmRPBanishSlot(to_skill(7587));
    boolean permission=active && aftercore && heart!="";
    string reason=!active ? "no active character" : permission ? "" : "native overwrite permission unavailable";
    p["banish.heartstone"]=new SmmRPResource("Heartstone banish overwrite permission",permission ? 1 : 0,active,reason);
    if (heart!="") p[heart]=new SmmRPResource("Heartstone banish overwrite permission",permission ? 1 : 0,active,reason);
}

void smmRPBanishSlots(SmmRPResource [string] p) {
    smmRPBanishSlots(p,my_id()>0,can_interact());
}

SmmRPResource [string] smmRPLiveResources() {
    SmmRPResource [string] p;
    boolean active=my_id()>0;
    p["mp.current"]=new SmmRPResource("MP on hand",active ? max(0,my_mp()) : 0,active,active ? "" : "no active character");
    p["turns.paid"]=new SmmRPResource("Adventures on hand",active ? max(0,my_adventures()) : 0,active,active ? "" : "no active character");
    p["food.sausage"]=smmRPSausageResource(active,property_exists("_sausagesEaten"),get_property("_sausagesEaten"));
    p["organ.stomach"]=new SmmRPResource("Unfilled stomach",active ? max(0,fullness_limit()-my_fullness()) : 0,active,active ? "" : "no active character");
    p["organ.liver"]=new SmmRPResource("Unfilled liver",active ? max(0,inebriety_limit()-my_inebriety()) : 0,active,active ? "" : "no active character");
    p["organ.spleen"]=new SmmRPResource("Unfilled spleen",active ? max(0,spleen_limit()-my_spleen_use()) : 0,active,active ? "" : "no active character");
    smmRPPool(p,"maiden.physical","Maiden Physical blessing","_blessingShieldPhysicalReceived",1,"boolean","familiar","Meat Shield Maiden");
    smmRPPool(p,"maiden.hot","Maiden Hot blessing","_blessingShieldHotReceived",1,"boolean","familiar","Meat Shield Maiden");
    smmRPPool(p,"maiden.cold","Maiden Cold blessing","_blessingShieldColdReceived",1,"boolean","familiar","Meat Shield Maiden");
    smmRPPool(p,"maiden.spooky","Maiden Spooky blessing","_blessingShieldSpookyReceived",1,"boolean","familiar","Meat Shield Maiden");
    smmRPPool(p,"maiden.stench","Maiden Stench blessing","_blessingShieldStenchReceived",1,"boolean","familiar","Meat Shield Maiden");
    smmRPPool(p,"maiden.sleaze","Maiden Sleaze blessing","_blessingShieldSleazeReceived",1,"boolean","familiar","Meat Shield Maiden");
    smmRPPool(p,"acorn.plants","Acorn plantings","_legendaryAcornsUsed",12,"used","item","legendary acorndion");
    smmRPPool(p,"sword.loot","Sword loot replacements","_swordOfSWordsKills",100,"used","familiar","Sword of S Words");
    smmRPPool(p,"sword.targets","Sword target changes","_swordOfSWordsMonsterChanged",3,"used","familiar","Sword of S Words");
    smmRPPool(p,"club.battlefield","Across the Battlefield","_clubEmBattlefieldUsed",5,"used","item","legendary seal-clubbing club");
    smmRPPool(p,"club.nextweek","Into Next Week","_clubEmNextWeekUsed",5,"used","item","legendary seal-clubbing club");
    smmRPPool(p,"club.backtime","Back in Time","_clubEmTimeUsed",5,"used","item","legendary seal-clubbing club");
    smmRPPool(p,"spade.digs","Spade successful digs","_archSpadeDigs",11,"used","item","Archaeologist's Spade");
    smmRPPool(p,"baseball.innings","Baseball innings","_baseballInnings",3,"used","item","Baseball Diamond");
    smmRPPool(p,"cup.jewels","Cup jewels","_cupOf13sJewels",13,"balance","item","Cup of 13s");
    smmRPPool(p,"heart.kill","Heartstone kills","_heartstoneKillUsed",5,"used","item","Heartstone");
    smmRPPool(p,"heart.banish","Heartstone banishes","_heartstoneBanishUsed",5,"used","item","Heartstone");
    smmRPPool(p,"heart.stun","Heartstone stuns","_heartstoneStunUsed",5,"used","item","Heartstone");
    smmRPPool(p,"heart.pals","Heartstone familiar buffs","_heartstonePalsUsed",5,"used","item","Heartstone");
    smmRPPool(p,"heart.buff","Heartstone attribute buffs","_heartstoneBuffUsed",5,"used","item","Heartstone");
    smmRPPool(p,"heart.luck","Heartstone Lucky","_heartstoneLuckUsed",1,"boolean","item","Heartstone");
    smmRPPool(p,"pasta.crafts","Pasta wand free crafts","_legendaryPastaWandCrafting",5,"used","item","legendary pasta wand");
    smmRPPool(p,"bat.swoop","Bat pickpockets","_batWingsSwoopUsed",11,"used","item","bat wings");
    smmRPPool(p,"rest.free","Free campground rests","timesRested",total_free_rests(),"used","aftercore","");
    smmRPPool(p,"mp.nuns","Nuns MP visits","nunsVisits",3,"used","nuns","");
    p["mp.pyec"]=smmRPExpressCardResource(active && can_interact() && is_unrestricted($item[Platinum Yendorian Express Card]),
        item_amount($item[Platinum Yendorian Express Card])>0,property_exists("expressCardUsed"),get_property("expressCardUsed"));
    smmRPPool(p,"mp.chill","License to Chill daily restore","_licenseToChillUsed",1,"boolean","item","License to Chill");
    smmRPPool(p,"mp.battery","Eternal car battery daily restore","_eternalCarBatteryUsed",1,"boolean","item","eternal car battery");
    smmRPPool(p,"mp.oscus","Oscus soda daily restore","oscusSodaUsed",1,"boolean","item","Oscus's neverending soda");
    smmRPPool(p,"bat.rest","Bat recovery","_batWingsRestUsed",11,"used","item","bat wings");
    smmRPPool(p,"bat.cauldron","Bat damage skills","_batWingsCauldronUsed",11,"used","item","bat wings");
    smmRPPool(p,"bat.savings","Bat turn savings","_batWingsFreeFights",5,"used","item","bat wings");
    smmRPPool(p,"skateboard.duplicate","Skateboard item duplicate","_epicMcTwistUsed",1,"boolean","item","pro skateboard");
    string mayamUsed=","+get_property("_mayamSymbolsUsed")+",";
    boolean mayamOwned=active && available_amount($item[Mayam Calendar])>0;
    foreach symbol in $strings[yam1,sword,vessel,fur,chair,eye,yam2,lightning,bottle,wood,meat,yam3,eyepatch,cheese,wall,yam4,clock,explosion]
        p["mayam."+symbol]=new SmmRPResource("Mayam "+symbol,mayamOwned && !mayamUsed.contains_text(","+symbol+",") ? 1 : 0,active,active ? "" : "no active character");
    smmRPPool(p,"camera.copies","Camera replacements","_backUpUses",11,"used","item","backup camera");
    smmRPPool(p,"mimic.eggs","Mimic egg creations","_mimicEggsObtained",11,"used","familiar","Chest Mimic");
    smmRPPool(p,"beret.busking","Beret busking","_beretBuskingUses",5,"used","item","prismatic beret");
    smmRPPool(p,"beret.blast","Beret blasts","_beretBlastUses",11,"used","item","prismatic beret");
    smmRPPool(p,"beret.boast","Beret boasts","_beretBoastUses",11,"used","item","prismatic beret");
    smmRPPool(p,"monodent.wave","Monodent wave","_seadentWaveUsed",1,"boolean","item","Monodent of the Sea");
    smmRPPool(p,"monodent.lightning","Monodent lightning","_seadentLightningUsed",11,"used","item","Monodent of the Sea");
    smmRPPool(p,"sweat.points","Sweatpants sweat","sweat",100,"balance","item","designer sweatpants");
    smmRPPool(p,"sweat.booze","Sweat booze reductions","_sweatOutSomeBoozeUsed",3,"used","item","designer sweatpants");
    smmRPPool(p,"cinch.points","Cinch","_cinchUsed",100,"used","item","Cincho de Mayo");
    smmRPPool(p,"glove.battery","Powerful Glove battery","_powerfulGloveBatteryPowerUsed",100,"used","item","Powerful Glove");
    smmRPPool(p,"meteor.replacements","Macrometeorites","_macrometeoriteUses",10,"used","skill","Macrometeorite");
    smmRPPool(p,"doctor.xray","Chest X-Rays","_chestXRayUsed",3,"used","item","Lil' Doctor™ bag");
    smmRPPool(p,"doctor.hammer","Reflex Hammers","_reflexHammerUsed",3,"used","item","Lil' Doctor™ bag");
    smmRPPool(p,"doctor.otoscope","Otoscopes","_otoscopeUsed",3,"used","item","Lil' Doctor™ bag");
    smmRPPool(p,"emotion.envy","Feel Envy","_feelEnvyUsed",3,"used","skill","Feel Envy");
    smmRPPool(p,"emotion.nostalgic","Feel Nostalgic","_feelNostalgicUsed",3,"used","skill","Feel Nostalgic");
    smmRPPool(p,"emotion.hatred","Feel Hatred","_feelHatredUsed",3,"used","skill","Feel Hatred");
    smmRPPool(p,"emotion.pride","Feel Pride","_feelPrideUsed",3,"used","skill","Feel Pride");
    smmRPPool(p,"saber.force","Saber Force","_saberForceUses",5,"used","item","Fourth of May Cosplay Saber");
    smmRPPool(p,"genie.wishes","Genie bottle wishes","_genieWishesUsed",3,"used","item","genie bottle");
    smmRPPool(p,"monkey.wishes","Monkey wishes","_monkeyPawWishesUsed",5,"used","item","cursed monkey's paw");
    smmRPPool(p,"time.minutes","Time-Spinner minutes","_timeSpinnerMinutesUsed",10,"used","item","Time-Spinner");
    smmRPPool(p,"latte.banish","Latte banish before refill","_latteBanishUsed",1,"boolean","item","latte lovers member's mug");
    smmRPPool(p,"latte.copy","Latte copy before refill","_latteCopyUsed",1,"boolean","item","latte lovers member's mug");
    smmRPPool(p,"latte.refills","Latte refills","_latteRefillsUsed",3,"used","item","latte lovers member's mug");
    smmRPPool(p,"mp.latte","Latte gulp before refill","_latteDrinkUsed",1,"boolean","item","latte lovers member's mug");
    smmRPPool(p,"kgb.darts","Briefcase darts","_kgbTranquilizerDartUses",3,"used","item","Kremlin's Greatest Briefcase");
    smmRPPool(p,"banish.snoke","Snokebombs","_snokebombUsed",3,"used","skill","Snokebomb");
    smmRPPool(p,"banish.ring","Middle finger ring","_mafiaMiddleFingerRingUsed",1,"boolean","item","mafia middle finger ring");
    smmRPPool(p,"scrapbook.charges","Scrapbook charges","scrapbookCharges",0,"balance","item","familiar scrapbook");
    smmRPPool(p,"embers","Sept-Embers","availableSeptEmbers",0,"balance","item","Sept-Ember Censer");
    smmRPPool(p,"leaves.fights","Burning-leaf fights","_leafMonstersFought",5,"used","campground","A Guide to Burning Leaves");
    smmRPPool(p,"photo.effects","Photo Booth effects","_photoBoothEffects",3,"used","clan","photo booth sized crate");
    smmRPPool(p,"catalog.credits","2002 catalog credits","availableMrStore2002Credits",0,"balance","item","2002 Mr. Store Catalog");
    smmRPPool(p,"taker.spice","TakerSpace spices","takerSpaceSpice",0,"balance","workshed","TakerSpace letter of Marque");
    smmRPPool(p,"taker.rum","TakerSpace rum","takerSpaceRum",0,"balance","workshed","TakerSpace letter of Marque");
    smmRPPool(p,"taker.anchor","TakerSpace anchors","takerSpaceAnchor",0,"balance","workshed","TakerSpace letter of Marque");
    smmRPPool(p,"taker.mast","TakerSpace masts","takerSpaceMast",0,"balance","workshed","TakerSpace letter of Marque");
    smmRPPool(p,"taker.silk","TakerSpace silk","takerSpaceSilk",0,"balance","workshed","TakerSpace letter of Marque");
    smmRPPool(p,"taker.gold","TakerSpace gold","takerSpaceGold",0,"balance","workshed","TakerSpace letter of Marque");
    smmRPPool(p,"shattering.kills","Shattering Punches","_shatteringPunchUsed",3,"used","skill","Shattering Punch");
    smmRPPool(p,"ginger.kills","Gingerbread Mob Hit","_gingerbreadMobHitUsed",1,"boolean","skill","Gingerbread Mob Hit");
    smmRPPool(p,"asdon.missile","Asdon missile","_missileLauncherUsed",1,"boolean","workshed","Asdon Martin keyfob");
    foreach color in $strings[Red,Blue,Yellow,Green,Purple] {
        SmmRPResource pool;
        pool.label = "Everything Looks " + color + " cooldown gate";
        pool.known = true;
        pool.remaining = have_effect(to_effect("Everything Looks " + color)) == 0 ? 1 : 0;
        p["color." + color.to_lower_case()] = pool;
    }
    p["asdon.fuel"]=new SmmRPResource("Asdon fuel",get_workshed()==$item[Asdon Martin keyfob (on ring)] ? max(0,get_fuel()) : 0,active,"");
    p["fury"]=new SmmRPResource("Fury",active ? max(0,my_fury()) : 0,active,"");
    p["yeti.xp"]=new SmmRPResource("Cooler Yeti experience",active && have_familiar($familiar[Cooler Yeti]) ? $familiar[Cooler Yeti].experience : 0,active,"");
    // One exclusive permission per native banisher, rather than inventing
    // ownership of individual FIFO slots. Reserving it protects existing
    // monster/phylum records against replacement by another task. It is
    // reusable and must be explicitly released, not booked as a daily charge.
    foreach i, sk in smmRPBanisherSkills() {
        string name=smmRPBanisherName(sk); string id=smmRPBanishSlot(sk);
        if (id!="") p[id]=new SmmRPResource(name+" overwrite permission ("+banisher_queue_size(name)+" native slots)",active ? 1 : 0,active,active ? "" : "no active character");
    }
    skill heart=to_skill(7587);
    if (smmRPBanishSlot(heart)!="") p[smmRPBanishSlot(heart)]=new SmmRPResource("Heartstone banish overwrite permission",active ? 1 : 0,active,active ? "" : "no active character");
    smmRPBanishSlots(p);
    return p;
}

string smmRPFingerprint(SmmRPResource [string] resources, SmmRPReservation [int] entries,
                        SmmRPContext context) {
    string value = smmRPEpoch() + "|" + context.owner + "|" + context.turn_value + "|"
        + context.collection + "|" + context.collection_budget;
    foreach id, r in resources value += "|" + id + ":" + r.known + ":" + r.remaining;
    foreach i, e in entries value += "|reserve:" + e.resource + ":" + e.owner + ":" + e.units;
    return value;
}

string smmRPModelFingerprint(SmmRPAction [string] actions) {
    string value;
    foreach id, a in actions {
        value += "|action:" + id + ":" + a.description + ":" + a.limit + ":" + a.eligible + ":" + a.valued
            + ":" + a.direct_meat + ":" + a.loot_value + ":" + a.adventure_delta + ":" + a.avoided_cost
            + ":" + a.input_cost + ":" + a.displaced_value + ":" + a.future_cost + ":" + a.goal
            + ":" + a.missing + ":" + a.collection_value + ":" + a.choice_group + ":" + a.choice;
        foreach pool, cost in a.costs value += ":cost:" + pool + "=" + cost;
    }
    return value;
}

// Search state is reset for every solve. ASH is sequential; no callbacks in search.
SmmRPAction [int] smmRPSearchActions;
string [int] smmRPSearchIDs;
float [int] smmRPSearchValue;
float [int] smmRPSearchUpper;
int [string] smmRPSearchRemaining;
int [string] smmRPSearchPicked;
string [string] smmRPSearchChoices;
SmmRPPlan smmRPSearchBest;
int smmRPSearchLimit;
boolean smmRPSearchStopped;
boolean [string] smmRPSearchRequiredGoals;
int [string] smmRPSearchGoalCounts;

void smmRPSearch(int index, float value) {
    if (smmRPSearchBest.nodes >= smmRPSearchLimit) { smmRPSearchStopped = true; return; }
    smmRPSearchBest.nodes += 1;
    // Every prefix is a feasible plan (all later quantities may be zero).
    boolean goalsMet=true;
    foreach goal, required in smmRPSearchRequiredGoals if (required && smmRPSearchGoalCounts[goal]<1) goalsMet=false;
    if (goalsMet && (!smmRPSearchBest.feasible || value > smmRPSearchBest.objective_value)) {
        smmRPSearchBest.feasible=true;
        smmRPSearchBest.objective_value = value;
        clear(smmRPSearchBest.quantity);
        foreach id, q in smmRPSearchPicked if (q > 0) smmRPSearchBest.quantity[id] = q;
    }
    if (index >= count(smmRPSearchActions) || value + smmRPSearchUpper[index] <= smmRPSearchBest.objective_value) return;
    SmmRPAction action = smmRPSearchActions[index];
    string id = smmRPSearchIDs[index];
    int maximum = action.limit;
    foreach resource, cost in action.costs maximum = min(maximum, smmRPSearchRemaining[resource] / cost);
    boolean has_choice = action.choice_group != "" && (smmRPSearchChoices contains action.choice_group);
    if (has_choice && smmRPSearchChoices[action.choice_group] != action.choice) maximum = 0;
    for q from maximum downto 0 {
        if (smmRPSearchStopped) return;
        smmRPSearchPicked[id] = q;
        foreach resource, cost in action.costs smmRPSearchRemaining[resource] -= q * cost;
        if (q > 0 && action.choice_group != "" && !has_choice) smmRPSearchChoices[action.choice_group] = action.choice;
        if (action.goal!="") smmRPSearchGoalCounts[action.goal]+=q;
        smmRPSearch(index + 1, value + q * smmRPSearchValue[index]);
        if (action.goal!="") smmRPSearchGoalCounts[action.goal]-=q;
        foreach resource, cost in action.costs smmRPSearchRemaining[resource] += q * cost;
        if (q > 0 && action.choice_group != "" && !has_choice) remove smmRPSearchChoices[action.choice_group];
    }
    remove smmRPSearchPicked[id];
}

SmmRPPlan smmRPSolveRequiringGoals(SmmRPAction [string] actions, SmmRPResource [string] resources,
                    SmmRPReservation [int] reservations, SmmRPContext context,boolean [string] requiredGoals) {
    clear(smmRPSearchActions); clear(smmRPSearchIDs); clear(smmRPSearchValue);
    clear(smmRPSearchUpper); clear(smmRPSearchRemaining); clear(smmRPSearchPicked);
    clear(smmRPSearchChoices);
    clear(smmRPSearchGoalCounts); smmRPSearchRequiredGoals=requiredGoals;
    smmRPSearchBest = new SmmRPPlan(); smmRPSearchStopped = false;
    smmRPSearchLimit = min(1000000, max(1, context.node_limit));
    smmRPSearchBest.valid = true;
    smmRPSearchBest.fingerprint = smmRPFingerprint(resources, reservations, context) + smmRPModelFingerprint(actions);
    foreach goal, required in requiredGoals if (required) {
        if (!context.collection || !smmRPIdentifier(goal)) {
            smmRPSearchBest.valid=false; smmRPSearchBest.error="Invalid required collection goal"; return smmRPSearchBest;
        }
        smmRPSearchBest.fingerprint+="|required-goal:"+goal;
    }
    if (!smmRPIdentifier(context.owner) || !(context.turn_value >= 0 && context.turn_value <= 1000000000.0) || context.collection_budget < 0) {
        smmRPSearchBest.valid = false; smmRPSearchBest.error = "invalid planning context";
        return smmRPSearchBest;
    }
    // Validate supplied inputs before subtracting reservations: a negative hold
    // would otherwise create spendable capacity beyond the physical snapshot.
    foreach i, hold in reservations if (!smmRPIdentifier(hold.resource) || !smmRPIdentifier(hold.owner)
        || hold.units<0 || hold.units>1000000000) {
        smmRPSearchBest.valid=false; smmRPSearchBest.error="Invalid supplied allocation reservation";
        return smmRPSearchBest;
    }
    foreach id, pool in resources if (!smmRPIdentifier(id) || (pool.known && (pool.remaining<0 || pool.remaining>1000000000))) {
        smmRPSearchBest.valid=false; smmRPSearchBest.error="Invalid supplied physical allocation capacity";
        return smmRPSearchBest;
    }
    boolean [string] knownResources;
    foreach resource, pool in resources {
        string key=smmRPResourceKey(resource);
        knownResources[key]=(!(knownResources contains key) || knownResources[key]) && pool.known;
        smmRPSearchRemaining[key]=smmRPSpendable(resource,context.owner,resources,reservations);
    }
    smmRPSearchRemaining["budget.collection"] = context.collection_budget;
    foreach id, original in actions {
        SmmRPAction action = smmRPCloneAction(original);
        string reason;
        int [string] canonicalCosts;
        foreach resource, cost in action.costs {
            string key=smmRPResourceKey(resource);
            if (canonicalCosts contains key) reason="duplicate aliases for resource: "+key;
            canonicalCosts[key]=cost;
        }
        action.costs=canonicalCosts;
        if (!smmRPIdentifier(id)) reason = "invalid action ID";
        else if (!action.eligible) reason = action.unavailable_reason == "" ? "ineligible" : action.unavailable_reason;
        else if (!action.valued) reason = action.unavailable_reason == "" ? "value not supplied" : action.unavailable_reason;
        else if (action.limit <= 0) reason = "no uses requested";
        else if (action.limit > 10000) reason = "action limit exceeds 10000; split the planning horizon";
        float economic = smmRPEconomicValue(action, context);
        float objective = economic;
        if (reason == "" && !(economic >= -1000000000000.0 && economic <= 1000000000000.0))
            reason = "invalid or excessive valuation";
        if (reason == "" && action.goal != "") {
            if (!context.collection) reason = "collection mode disabled";
            else if (action.missing <= 0) reason = "collection goal complete";
            else if (!(action.collection_value >= 0 && action.collection_value <= 1000000000.0) || economic < -1000000000.0)
                reason = "collection valuation exceeds supported range";
            else {
                action.limit = min(action.limit, action.missing);
                objective += max(0, action.collection_value);
                if (economic < 0) action.costs["budget.collection"] = ceil(-economic);
            }
        }
        if (reason == "" && objective <= 0) reason = "not positive marginal value";
        if (reason == "") foreach resource, cost in action.costs {
            if (cost <= 0) { reason = "invalid nonpositive resource cost: " + resource; break; }
            if (resource == "budget.collection" && action.goal == "") {
                reason = "collection budget is reserved for goal actions"; break;
            }
            if (resource != "budget.collection" && !knownResources[resource]) {
                reason = "unknown resource: " + resource; break;
            }
            if (smmRPSearchRemaining[resource] < cost) {
                reason = "exhausted, unavailable or reserved: " + resource; break;
            }
        }
        if (reason == "" && action.choice_group != "" && action.choice == "") reason = "missing exclusive choice";
        smmRPSearchBest.reason[id] = reason;
        if (reason != "") continue;
        int index = count(smmRPSearchActions);
        smmRPSearchActions[index] = action;
        smmRPSearchIDs[index] = id;
        smmRPSearchValue[index] = objective;
    }
    // Optimistic bound ignores shared capacity and choice conflicts; therefore safe.
    float upper;
    if (count(smmRPSearchActions) > 64) {
        smmRPSearchBest.valid = false; smmRPSearchBest.error = "more than 64 candidates; split the planning block";
        return smmRPSearchBest;
    }
    if (count(smmRPSearchActions) > 0) for index from count(smmRPSearchActions)-1 downto 0 {
        upper += smmRPSearchActions[index].limit * smmRPSearchValue[index];
        smmRPSearchUpper[index] = upper;
    }
    smmRPSearch(0, 0.0);
    smmRPSearchBest.optimal = !smmRPSearchStopped;
    foreach id, action in actions {
        int q = smmRPSearchBest.quantity[id];
        smmRPSearchBest.economic_value += q * smmRPEconomicValue(action, context);
        if (smmRPSearchBest.reason[id] == "") smmRPSearchBest.reason[id] = q > 0 ? "selected" : "better competing allocation";
    }
    return smmRPSearchBest;
}

SmmRPPlan smmRPSolve(SmmRPAction [string] actions,SmmRPResource [string] resources,
                    SmmRPReservation [int] reservations,SmmRPContext context) {
    boolean [string] none;
    return smmRPSolveRequiringGoals(actions,resources,reservations,context,none);
}

boolean smmRPPlanIsCurrent(SmmRPPlan plan, SmmRPAction [string] actions, SmmRPResource [string] resources,
                           SmmRPReservation [int] reservations, SmmRPContext context) {
    return plan.valid && plan.fingerprint == smmRPFingerprint(resources, reservations, context) + smmRPModelFingerprint(actions);
}

// A refused target must never cost its owner a hold: with one in the model, a
// reservation may only add to or keep what the owner already has, and an
// emptied plan is not written at all. A model without refusals is unaffected,
// so an empty plan still releases the owner's holds on purpose. "Emptied" means
// nothing was selected: a selected action may charge no ledger pool.
boolean smmRPRefusalBlocksReserve(SmmRPAction [string] actions,int [string] quantity,int [string] demand,
                                  SmmRPReservation [int] entries,string owner) {
    boolean refused;
    foreach id, action in actions if (action.refused != "") refused=true;
    if (!refused) return false;
    int [string] held;
    foreach i, e in entries if (e.owner == owner && e.units > 0) held[smmRPResourceKey(e.resource)] += e.units;
    foreach pool, units in held if (demand[pool] < units) return true;
    foreach id, q in quantity if (q > 0) return false;
    return true;
}

// Reserve a reviewed plan in one ledger write, after a fresh local snapshot.
// Forecast carrier and collection budgets remain local to this block.
boolean smmRPReservePlan(SmmRPPlan plan, SmmRPAction [string] actions,
                         SmmRPResource [string] planned_resources, SmmRPContext context) {
    SmmRPResource [string] fresh=smmRPLiveResources();
    foreach id, resource in planned_resources {
        if (fresh contains id) continue;
        if (id != "carrier.free") return false;
        fresh[id]=resource;
    }
    SmmRPReservation [int] entries=smmRPReservations();
    if (!smmRPPlanIsCurrent(plan,actions,fresh,entries,context)) return false;
    SmmRPPlan checked=smmRPSolve(actions,fresh,entries,context);
    if (!checked.valid) return false;
    foreach id, a in actions if (checked.quantity[id] != plan.quantity[id]) return false;
    foreach id, q in plan.quantity if (!(actions contains id)) return false;
    int [string] demand;
    foreach id, q in plan.quantity foreach pool, cost in actions[id].costs {
        if (pool == "carrier.free" || pool == "budget.collection") continue;
        demand[smmRPResourceKey(pool)] += q*cost;
    }
    if (smmRPRefusalBlocksReserve(actions,plan.quantity,demand,entries,context.owner)) return false;
    SmmRPReservation [int] updated;
    foreach i, e in entries if (e.owner != context.owner) updated[count(updated)]=e;
    foreach pool, units in demand {
        if (units > smmRPSpendable(pool,context.owner,fresh,entries)) return false;
        if (units > 0) updated[count(updated)]=new SmmRPReservation(pool,context.owner,units);
    }
    smmRPSaveReservations(updated);
    return true;
}

int [string] smmRPObserved() {
    int [string] observed;
    if (get_property("smmPlanner.observationEpoch")!=smmRPEpoch()) return observed;
    foreach i, pair in get_property("smmPlanner.observed").split_string(",") {
        string [int] fields=pair.split_string("=");
        if (count(fields)==2 && smmRPIdentifier(fields[0]) && fields[1].is_integer() && fields[1].to_int()>0)
            observed[fields[0]]=fields[1].to_int();
    }
    return observed;
}

int [string] smmRPUnattributed(SmmRPResource [string] before,SmmRPResource [string] after,int [string] observedBefore,int [string] observedNow) {
    int [string] spent;
    foreach id, previous in before {
        if (!(after contains id) || !previous.known || !after[id].known) continue;
        int nested=max(0,observedNow[id]-observedBefore[id]);
        spent[id]=max(0,previous.remaining-after[id].remaining-nested);
    }
    return spent;
}

SmmRPLease smmRPBegin(string owner) {
    if (!smmRPIdentifier(owner)) abort("Invalid resource planner owner.");
    SmmRPLease lease;
    lease.owner=owner; lease.epoch=smmRPEpoch(); lease.before=smmRPLiveResources();
    lease.observed=smmRPObserved();
    lease.previous_owner=get_property("smmPlanner.owner");
    set_property("smmPlanner.owner",owner);
    return lease;
}

boolean smmRPReserve(string resource, string owner, int units) {
    if (!smmRPIdentifier(resource) || !smmRPIdentifier(owner) || units < 0) return false;
    SmmRPResource [string] resources = smmRPLiveResources();
    SmmRPReservation [int] entries = smmRPReservations();
    if (!(resources contains resource) || !resources[resource].known) return false;
    if (units > smmRPSpendable(resource, owner, resources, entries)) return false;
    boolean found;
    foreach i, entry in entries if (entry.resource == resource && entry.owner == owner) {
        entries[i].units = units; found = true;
    }
    if (!found && units > 0) entries[count(entries)] = new SmmRPReservation(resource, owner, units);
    smmRPSaveReservations(entries);
    return true;
}

// Commit only observed consumption. Call around the worker's action, not its macro submission.
// Reservations are promises, never pretend-used Mafia counters.
void smmRPCommitObserved(string owner,int [string] spent) {
    SmmRPReservation [int] entries = smmRPReservations();
    foreach i, entry in entries {
        string id = entry.resource;
        if (entry.owner != owner) continue;
        entries[i].units = max(0, entry.units - spent[id]);
    }
    smmRPSaveReservations(entries);
    int [string] observed=smmRPObserved();
    foreach id, units in spent if (units>0) observed[id]+=units;
    string packed;
    foreach id, units in observed packed+=(packed=="" ? "" : ",")+id+"="+units;
    set_property("smmPlanner.observationEpoch",smmRPEpoch());
    set_property("smmPlanner.observed",packed);
}

void smmRPObserve(string owner, SmmRPResource [string] before, SmmRPResource [string] after) {
    int [string] empty;
    smmRPCommitObserved(owner,smmRPUnattributed(before,after,empty,empty));
}

void smmRPFinish(SmmRPLease lease) {
    try {
        if (lease.epoch == smmRPEpoch()) smmRPCommitObserved(lease.owner,smmRPUnattributed(lease.before,smmRPLiveResources(),lease.observed,smmRPObserved()));
    } finally {
        set_property("smmPlanner.owner",lease.previous_owner);
    }
}

// Prices are explicit realizable values supplied by the caller. Unknown prices,
// conditional drops and unknown drop rates fail closed rather than become zero.
SmmRPLootEstimate smmRPLootValue(monster mob, float item_bonus, float [item] sale_values) {
    SmmRPLootEstimate estimate;
    estimate.complete=true;
    if (mob == $monster[none]) { estimate.complete=false; estimate.reason="no monster"; return estimate; }
    foreach i, drop in item_drops_array(mob) {
        if (drop.type == "p" || drop.type == "b" || drop.type == "a") continue;
        if ((drop.type != "" && drop.type != "n" && drop.type != "f") || drop.rate <= 0) {
            estimate.complete=false; estimate.reason="unsupported drop condition/rate: " + drop.drop; continue;
        }
        if (!(sale_values contains drop.drop) || !(sale_values[drop.drop] >= 0 && sale_values[drop.drop] <= 1000000000.0)) {
            estimate.complete=false; estimate.reason="missing/invalid sale value: " + drop.drop; continue;
        }
        float chance=min(1.0,max(0.0,drop.rate * (drop.type == "f" ? 1.0 : 1.0+item_bonus/100.0)/100.0));
        estimate.value += chance*sale_values[drop.drop];
    }
    return estimate;
}

SmmRPAction smmRPSwordCandidate(monster native, monster target, int carriers,
                               float native_item_bonus, float sword_item_bonus,
                               float familiar_and_gear_displacement, float [item] sale_values,
                               boolean verified_carrier) {
    SmmRPAction action=smmRPNewAction("Sword replaces " + native + " loot with " + target,carriers,0);
    action.costs["sword.loot"]=1; action.costs["carrier.free"]=1;
    action.eligible=verified_carrier && native != $monster[none] && target != $monster[none]
        && native.copyable && target.copyable && !native.boss && !target.boss;
    action.unavailable_reason="carrier or monster is not verified eligible";
    if (target.to_int() != get_property("swordOfSWordsMonster").to_int()) {
        action.eligible=false; action.unavailable_reason="Sword target must already be configured; target changes need a separate setup plan";
    }
    SmmRPLootEstimate original=smmRPLootValue(native,native_item_bonus,sale_values);
    SmmRPLootEstimate replacement=smmRPLootValue(target,sword_item_bonus,sale_values);
    action.valued=original.complete && replacement.complete;
    action.loot_value=replacement.value;
    action.displaced_value=original.value + familiar_and_gear_displacement;
    if (action.eligible && !action.valued) action.unavailable_reason=original.complete ? replacement.reason : original.reason;
    return action;
}

string smmRPSkillResource(skill sk) {
    // These skill display names may change after Heartstone word unlocks.
    switch (sk.to_int()) {
    case 7586: return "heart.kill";
    case 7587: return "heart.banish";
    case 7588: return "heart.stun";
    case 7589: return "heart.luck";
    case 7590: return "heart.pals";
    case 7591: return "heart.buff";
    case 7593: return "sword.targets";
    }
    switch (sk.to_string()) {
    case "Chest X-Ray": return "doctor.xray";
    case "Reflex Hammer": return "doctor.hammer";
    case "Otoscope": return "doctor.otoscope";
    case "Beret Busking": return "beret.busking";
    case "Beret Blast": return "beret.blast";
    case "Beret Boast": return "beret.boast";
    case "Swoop like a Bat": return "bat.swoop";
    case "Do an epic McTwist!": return "skateboard.duplicate";
    case "Rest upside down": return "bat.rest";
    case "Summon Cauldron of Bats": return "bat.cauldron";
    case "Macrometeorite": return "meteor.replacements";
    case "Back-Up to your Last Enemy": return "camera.copies";
    case "CHEAT CODE: Replace Enemy":
    case "CHEAT CODE: Invisible Avatar":
    case "CHEAT CODE: Triple Size":
    case "CHEAT CODE: Shrink Enemy": return "glove.battery";
    case "Feel Envy": return "emotion.envy";
    case "Feel Nostalgic": return "emotion.nostalgic";
    case "Feel Hatred": return "emotion.hatred";
    case "Snokebomb": return "banish.snoke";
    case "Show them your ring": return "banish.ring";
    case "Feel Pride": return "emotion.pride";
    case "Use the Force": return "saber.force";
    case "KGB tranquilizer dart": return "kgb.darts";
    case "Throw Latte on Opponent": return "latte.banish";
    case "Offer Latte to Opponent": return "latte.copy";
    case "Gulp Latte": return "mp.latte";
    case "Show Your Boring Familiar Pictures": return "scrapbook.charges";
    case "Shattering Punch": return "shattering.kills";
    case "Gingerbread Mob Hit": return "ginger.kills";
    case "Asdon Martin: Missile Launcher": return "asdon.missile";
    case "Sweat Out Some Booze": return "sweat.booze";
    case "Cincho: Confetti Extravaganza":
    case "Cincho: Dispense Salt and Lime":
    case "Cincho: Fiesta Exit":
    case "Cincho: Party Foul":
    case "Cincho: Party Soundtrack":
    case "Cincho: Projectile Piñata": return "cinch.points";
    case "Club 'Em Across the Battlefield": return "club.battlefield";
    case "Club 'Em Into Next Week": return "club.nextweek";
    case "Club 'Em Back in Time": return "club.backtime";
    case "Sea *dent: Throw a Lightning Bolt": return "monodent.lightning";
    case "Sea *dent: Summon a Wave": return "monodent.wave";
    case "Darts: Aim for the Bullseye":
    case "Blow the Red Candle!":
    case "Free-for-all": return "color.red";
    case "Spring Away":
    case "Blow the Green Candle!": return "color.green";
    case "Blow the Yellow Candle!": return "color.yellow";
    case "Blow the Purple Candle!": return "color.purple";
    case "Blow the Blue Candle!": return "color.blue";
    }
    return "";
}

int smmRPSkillCost(skill sk) {
    switch (sk.to_string()) {
    case "CHEAT CODE: Replace Enemy": return 10;
    case "CHEAT CODE: Invisible Avatar":
    case "CHEAT CODE: Triple Size": return 5;
    case "CHEAT CODE: Shrink Enemy": return 5;
    case "Show Your Boring Familiar Pictures": return 100;
    case "Cincho: Confetti Extravaganza":
    case "Cincho: Party Foul":
    case "Cincho: Projectile Piñata": return 5;
    case "Cincho: Dispense Salt and Lime":
    case "Cincho: Party Soundtrack": return 25;
    case "Cincho: Fiesta Exit": return 60;
    }
    return 1;
}

string smmRPOwner() {
    string owner=get_property("smmPlanner.owner");
    return owner=="" ? "legacy" : owner;
}

// Only explicit holds constrain legacy callers. Native methods still decide
// ordinary eligibility, including recovery and deliberate overdrinking.
int smmRPAllowedUses(int limit, int [string] costs, string owner,
                     SmmRPResource [string] resources, SmmRPReservation [int] entries) {
    if (limit<0) return 0;
    foreach resource, cost in costs {
        if (cost<0) return 0;
        if (cost==0 || smmRPReservedForOthers(resource,owner,entries)==0) continue;
        limit=min(limit,smmRPSpendable(resource,owner,resources,entries)/cost);
    }
    return limit;
}

int smmRPAllowedUses(int limit, int [string] costs) {
    return smmRPAllowedUses(limit,costs,smmRPOwner(),smmRPLiveResources(),smmRPReservations());
}

int [string] smmRPItemCosts(item it) {
    int [string] costs;
    if (it==$item[magical sausage]) costs["food.sausage"]=1;
    if (it==$item[Oscus's neverending soda]) costs["mp.oscus"]=1;
    if (it==$item[License to Chill]) costs["mp.chill"]=1;
    if (it==$item[Platinum Yendorian Express Card]) costs["mp.pyec"]=1;
    if (it==$item[eternal car battery]) costs["mp.battery"]=1;
    if (it.fullness>0) costs["organ.stomach"]=it.fullness;
    if (it.inebriety>0) costs["organ.liver"]=it.inebriety;
    if (it.spleen>0) costs["organ.spleen"]=it.spleen;
    return costs;
}

boolean smmRPMayConsume(int quantity,item it) {
    return quantity>0 && it!=$item[none] && smmRPAllowedUses(quantity,smmRPItemCosts(it))>=quantity;
}

// Existing selectors use this only when explicit current-epoch reservations exist.
// Unmapped skills still honor an explicit MP hold. This is a reservation gate, not
// an assertion of combat eligibility or support for arbitrary externally-run macros.
int [string] smmRPSkillCosts(skill sk) {
    string pool = smmRPSkillResource(sk);
    int [string] costs;
    if (pool!="") costs[pool]=smmRPSkillCost(sk);
    if (sk!=$skill[none] && mp_cost(sk)>0) costs["mp.current"]=mp_cost(sk);
    if (sk == $skill[Sweat Out Some Booze]) costs["sweat.points"]=25;
    if (sk == $skill[Asdon Martin: Missile Launcher]) costs["color.yellow"]=1;
    string source=smmRPBanisherName(sk);
    string permission=smmRPBanishSlot(sk);
    if (permission!="") {
        costs[permission]=1;
        if (!banisher_is_turn_free(source)) costs["turns.paid"]=1;
    }
    // KoLmafia SkillDatabase.getFuelCost: all installed Asdon combat skills
    // spend the same tank, so each must honor another owner's fuel hold.
    if (sk==$skill[Asdon Martin: Missile Launcher]) costs["asdon.fuel"]=100;
    if (sk==$skill[Asdon Martin: Bean Bag Cannon]) costs["asdon.fuel"]=10;
    if (sk==$skill[Asdon Martin: Spring-Loaded Front Bumper]) costs["asdon.fuel"]=50;
    if (sk==$skill[Batter Up!]) costs["fury"]=5;
    return costs;
}

int smmRPAllowedSkillUses(skill sk, int existing_limit,string owner,SmmRPResource [string] resources,SmmRPReservation [int] entries) {
    return smmRPAllowedUses(existing_limit,smmRPSkillCosts(sk),owner,resources,entries);
}

int smmRPAllowedSkillUses(skill sk, int existing_limit) {
    if (get_property("smmPlanner.reservationEpoch") != smmRPEpoch()
        || get_property("smmPlanner.reservations") == "") return existing_limit;
    return smmRPAllowedSkillUses(sk,existing_limit,smmRPOwner(),smmRPLiveResources(),smmRPReservations());
}

// Interpreter-local preparation hook. Cooperative callers cast one at a time
// so escalating costs (including librams) are re-read before native recovery.
string smmRPCastAdapter;
boolean smmRPCastPreparing;
boolean smmRPPrepareCast(skill sk) {
 if (smmRPCastPreparing || sk==$skill[none]) return false;
 if (smmRPCastAdapter=="") return true;
 try {
  smmRPCastPreparing=true;
  string adapter=smmRPCastAdapter;
  return call boolean adapter(sk);
 } finally { smmRPCastPreparing=false; }
}
boolean smmRPUseSkill(int quantity,skill sk) {
 if (quantity<1 || sk==$skill[none] || smmRPAllowedSkillUses(sk,quantity)<quantity) return false;
 if (smmRPCastAdapter=="") return use_skill(quantity,sk);
 for i from 1 to quantity
  if (!smmRPPrepareCast(sk) || smmRPAllowedSkillUses(sk,1)<1 || !use_skill(1,sk)) return false;
 return true;
}
boolean smmRPUseSkill(skill sk,int quantity) { return smmRPUseSkill(quantity,sk); }

// Keep the native page-returning overload for combat and receipt callers.
string smmRPUseSkill(skill sk) {
 if (sk==$skill[none] || !smmRPPrepareCast(sk) || smmRPAllowedSkillUses(sk,1)<1)
  abort("Resource planner: skill preparation or reservation refused: "+sk);
 return use_skill(sk);
}

record SmmRPBanishNeed {
    monster target;
    int horizon;
    float value;
    boolean valued;
};
record SmmRPBanishPrice {
    float per_cast;
    float displaced;
    boolean valued;
};
record SmmRPBanishSource {
    skill cast;
    int duration;
    int casts;
    boolean available;
    boolean phylum;
    float per_cast;
    float displaced;
    int [string] costs;
};

int smmRPBanishCasts(int horizon,int duration) {
    if (horizon<1 || horizon>10000 || duration==0 || duration< -1) return 0;
    return duration== -1 ? 1 : 1+(horizon-1)/duration;
}

// KoLmafia flags no immunity on the ordinary Shadow Rift monsters, yet banishes
// do not hold there, so they come from its location data (loaded once).
boolean [monster] smmRPShadowRiftFoes;
boolean smmRPShadowRiftFoe(monster foe) {
    if (count(smmRPShadowRiftFoes)==0)
        foreach place in $locations[] if (place.zone=="Shadow Rift")
            foreach i, native in get_monsters(place) smmRPShadowRiftFoes[native]=true;
    return smmRPShadowRiftFoes contains foe;
}

// Why a banish cannot hold on this monster, or "" when it can. Shared by the
// horizon planner and the timeline solver.
string smmRPBanishImmunity(monster foe) {
    if (foe==$monster[none]) return "";
    if (foe.boss) return "boss";
    if (foe.attributes.contains_text("NOBANISH")) return "NOBANISH";
    if (smmRPShadowRiftFoe(foe)) return "Shadow Rift";
    return "";
}

// The requested targets no banish can hold on, each with its reason. A target
// is listed even when its need has no value or an unusable ID.
string [monster] smmRPBanishRefusals(SmmRPBanishNeed [string] needs) {
    string [monster] refused;
    foreach id, need in needs {
        string why=smmRPBanishImmunity(need.target);
        if (why!="") refused[need.target]=why;
    }
    return refused;
}

string smmRPBanishRefusalText(string [monster] refused) {
    string text;
    foreach foe, why in refused text+=(text=="" ? "" : ", ")+foe+" ("+why+")";
    return text;
}

// A refused target stays in the result as one ineligible action that names it:
// a report shows why, and a reservation cannot mistake it for an empty request.
SmmRPAction [string] smmRPBanishCandidates(SmmRPBanishNeed [string] needs,SmmRPBanishSource [string] sources) {
    SmmRPAction [string] actions;
    string [monster] refused=smmRPBanishRefusals(needs);
    foreach foe, why in refused {
        SmmRPAction action=smmRPNewAction("Banish "+foe,0,0);
        action.eligible=false;
        action.refused="refused target: "+foe+" ("+why+")";
        action.unavailable_reason=action.refused;
        // Keyed by name: some monsters (Ed's phases) share an ID.
        actions["banish.refused."+create_matcher("[^a-zA-Z0-9]+",foe.to_string()).replace_all("_")]=action;
    }
    foreach id, need in needs {
        if (!smmRPIdentifier(id) || !need.valued || need.target==$monster[none] || refused contains need.target || need.value<0 || need.value>1000000000.0) continue;
        foreach sourceId, source in sources {
            if (!smmRPIdentifier(sourceId) || !source.available || source.phylum || source.cast==$skill[none]
                || source.per_cast<0 || source.displaced<0) continue;
            int casts=smmRPBanishCasts(need.horizon,source.duration);
            if (casts<1 || casts>source.casts) continue;
            SmmRPAction action=smmRPNewAction("Banish "+need.target+" across "+need.horizon+" encounters with "+casts+" × "+source.cast,1,need.value);
            action.input_cost=casts*source.per_cast;
            action.displaced_value=source.displaced;
            action.choice_group="banish.target."+need.target.to_int(); action.choice=id+":"+sourceId;
            boolean valid=true;
            boolean permission;
            foreach pool, cost in source.costs {
                // A source's FIFO overwrite permission is held once; its
                // physical charges, MP/fuel/fury and paid turns repeat.
                int repeats=pool.starts_with("banish.slot.") ? 1 : casts;
                if (pool.starts_with("banish.slot.")) permission=true;
                if (cost<1 || cost>2000000000/repeats) { valid=false; break; }
                action.costs[pool]=cost*repeats;
            }
            if (!valid || !permission) continue;
            action.adventure_delta=-action.costs["turns.paid"];
            actions[id+":"+sourceId]=action;
        }
    }
    return actions;
}

void smmRPReport(SmmRPPlan plan, SmmRPAction [string] actions, SmmRPContext context) {
    if (!plan.valid) { print("Resource planner: " + plan.error, "red"); return; }
    print("Resource planner for " + context.owner + ": economic delta " + plan.economic_value
        + " Meat; objective " + plan.objective_value + "; " + plan.nodes + " search nodes; "
        + (plan.optimal ? "optimal within supplied model" : "bounded feasible result; search limit reached"), "blue");
    foreach id, action in actions print(id + ": " + plan.quantity[id] + " / " + action.limit + " — " + plan.reason[id]);
}

record SmmRPMarginal { boolean known; float economic; float objective; string reason; };
SmmRPMarginal [string] smmRPMarginals(SmmRPAction [string] actions,SmmRPResource [string] resources,
 SmmRPReservation [int] reservations,SmmRPContext context) {
 SmmRPMarginal [string] result;
 SmmRPPlan baseline=smmRPSolve(actions,resources,reservations,context);
 SmmRPResource [string] physical;
 foreach pool, resource in resources {
  string key=smmRPResourceKey(pool);
  if (!(physical contains key)) physical[key]=new SmmRPResource(resource.label,resource.remaining,resource.known,resource.reason);
  else {
   physical[key].known=physical[key].known && resource.known;
   physical[key].remaining=min(physical[key].remaining,resource.remaining);
  }
 }
 foreach pool, resource in resources {
  string key=smmRPResourceKey(pool);
  SmmRPMarginal quote; boolean modeled; boolean complete=true;
  foreach id, action in actions if (action.eligible && action.limit>0
      && (action.goal=="" || (context.collection && action.missing>0))) {
   boolean usesPool; boolean actionComplete=true;
   boolean [string] costKeys;
   foreach costPool, units in action.costs {
    string costKey=smmRPResourceKey(costPool);
    if (costKey==key) usesPool=true;
    if (!(physical contains costKey) || !physical[costKey].known || units<1 || (costKeys contains costKey)) actionComplete=false;
    costKeys[costKey]=true;
   }
   if (!usesPool) continue;
   modeled=true;
   if (!action.valued || !actionComplete) complete=false;
  }
  if (!modeled) quote.reason="no modeled compatible use; actual value unknown";
  else if (!complete || !physical[key].known) quote.reason="incomplete competing values or resource capacities";
  else if (smmRPSpendable(pool,context.owner,resources,reservations)<1) quote.reason="no unreserved unit available to value";
  else if (!baseline.valid || !baseline.optimal) quote.reason="baseline search did not establish an optimum";
  else {
   SmmRPResource [string] reduced;
   foreach id, original in resources reduced[id]=new SmmRPResource(original.label,original.remaining,original.known,original.reason);
   foreach id, original in resources if (smmRPResourceKey(id)==key) reduced[id].remaining=physical[key].remaining-1;
   SmmRPPlan without=smmRPSolve(actions,reduced,reservations,context);
   if (!without.valid || !without.optimal) quote.reason="reduced-capacity search did not establish an optimum";
   else {
    quote.known=true; quote.economic=baseline.economic_value-without.economic_value;
    quote.objective=max(0.0,baseline.objective_value-without.objective_value);
    quote.reason="loss from removing one unreserved unit within the complete supplied model";
   }
  }
  result[pool]=quote;
 }
 return result;
}
