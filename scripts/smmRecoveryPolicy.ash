import <smmResourcePlanner.ash>

// A recovery request is an absolute resource target, not the missing amount.
int smmRecoveryConfiguredTarget(int current,int maximum,int requested,float threshold,float target) {
 if (current<0 || maximum<0 || requested<0 || !(threshold>=-1 && threshold<=1) || !(target>=-1 && target<=1)) return -1;
 if (requested>0) return min(requested,maximum);
 if (threshold<0) return 0;
 int needed=min(maximum,max(0,threshold*maximum+1).to_int());
 if (current>=needed) return 0;
 return min(maximum,max(needed,max(0,target*maximum).to_int()));
}

int smmHealingCastsNeeded(int current,int maximum,int target,int healing) {
 if (current<0 || maximum<0 || healing<1) return 0;
 return ceil(max(0,min(target,maximum)-current).to_float()/healing);
}

boolean smmOwnedRecoveryItemReady(item it,int physical,int owned,int reserved,int allowed) {
 return it!=$item[none] && it.usable && !it.reusable && !it.combat_reusable
     && it.fullness==0 && it.inebriety==0 && it.spleen==0 && item_type(it)!="food" && item_type(it)!="booze" && item_type(it)!="spleen item"
     && physical>0 && owned>=physical && reserved>=0 && owned-reserved>=physical && allowed>=physical;
}

string smmRecoveryTrim(string value) {
 return replace_all(create_matcher("^\\s+|\\s+$",value),"");
}

boolean smmOwnedRecoveryNunsReady(string entry,string sidequestNunsCompleted,int visitsUsed,int allowedVisits) {
 if (smmRecoveryTrim(entry).to_lower_case()!="visit the nuns" || visitsUsed<0) return false;
 int remaining=max(0,3-visitsUsed);
 return smmRecoveryTrim(sidequestNunsCompleted).to_lower_case()=="fratboy" && remaining>0 && allowedVisits>=remaining;
}

// Native tracking has exactly four states. Validate before to_int(), which
// otherwise turns missing, malformed and overflowing counters into zero.
int smmRecoveryNunsVisitsUsed(string raw) {
 return create_matcher("^[0-3]\\z",raw).find() ? raw.to_int() : -1;
}

boolean smmRecoveryScriptOwnedSafe(string script) {
 return script=="" || script.to_lower_case()=="smmrecovery" || script.to_lower_case()=="smmrecovery.ash";
}

record SmmRecoveryState { int mp; int maxmp; int meat; int turns; int adventures; boolean active; };
boolean smmRecoveryPolicyTestMode;
SmmRecoveryState smmRecoveryTestState;
string [string] smmRecoveryTestProperties;
string smmRecoveryTestAction;
boolean smmRecoveryRunning;

SmmRecoveryState smmRecoveryState() {
 if (smmRecoveryPolicyTestMode) return smmRecoveryTestState;
 return new SmmRecoveryState(my_mp(),my_maxmp(),my_meat(),total_turns_played(),my_adventures(),my_id()>0);
}
string smmRecoveryProperty(string name) { return smmRecoveryPolicyTestMode ? smmRecoveryTestProperties[name] : get_property(name); }
void smmRecoverySetProperty(string name,string value) {
 if (smmRecoveryPolicyTestMode) smmRecoveryTestProperties[name]=value; else set_property(name,value);
}
