import <smmUtils.ash>
int checks;
int failures;
void check(boolean ok,string why) {
	checks+=1;
	if (!ok) { failures+=1; print("FAIL: "+why); }
}
void main() {
	check(!is_hatchling($item[none]),"none is never a hatchling");
	check(is_hatchling($item[mosquito larva]),"hatchlings come from Mafia's familiar data");
	check(!is_hatchling($item[seal tooth]),"ordinary items are not hatchlings");
	check(is_skillbook($item[the Crymbich Manuscript]),"the previous skillbooks are recognised");
	check(is_skillbook($item[tome of snowcone summoning]),"Mafia metadata recognises books outside the old list");
	check(!is_skillbook($item[none]) && !is_skillbook($item[seal tooth]),"nonbooks do not teach skills");
	check(freeGoofballsOffered("<a href='tavern.php?action=buygoofballs'>Take some goofballs (for free!)</a>"),"the actual free goofball offer is recognised");
	check(!freeGoofballsOffered("Buy some goofballs (1,000 Meat)"),"paid goofballs are refused");
	check(!freeGoofballsOffered("Get something else for free!"),"unrelated free offers do not trigger a purchase");
	check(numberologyUsesRemaining(3,1)==2,"extra manuals allow more than one daily numberology cast");
	check(numberologyUsesRemaining(7,0)==7 && numberologyUsesRemaining(3,3)==0,"numberology follows Mafia's recorded skill level and daily exhaustion");
	check(numberologyUsesRemaining(0,0)==0,"no manuals grant no casts");
	check(isToteSwitchSafe(false,0,0,0),"exhausted tote items may be changed");
	check(!isToteSwitchSafe(false,1,0,0) && !isToteSwitchSafe(false,0,1,0) && !isToteSwitchSafe(false,0,0,1),"all three carried charge types are protected");
	check(isToteSwitchSafe(true,1,1,1),"subsequent changes do not erase carried charges");
	item [familiar] gear;
	gear[$familiar[Pocket Professor]]=$item[tiny stillsuit];
	gear[$familiar[Grey Goose]]=$item[none];
	check(stillsuitRecipient($familiar[Mosquito],gear)==$familiar[none],"an existing parked stillsuit is left in place");
	gear[$familiar[Pocket Professor]]=$item[amulet coin];
	check(stillsuitRecipient($familiar[Mosquito],gear)==$familiar[Grey Goose],"occupied familiar slots are preserved");
	check(stillsuitRecipient($familiar[Grey Goose],gear)==$familiar[none],"the active familiar is never displaced");
	clear(gear);
	check(stillsuitRecipient($familiar[Mosquito],gear)==$familiar[none],"no familiar is invented on an empty account");
	check(boomboxSong("meat")=="Total Eclipse of Your Meat" && boomboxSong("dr")=="Remainin' Alive","boombox commands map to actual song names");
	check(!setBoombox("unrecognised"),"an unknown boombox command is refused without a request");
	check(!restoreState(),"restoring without a saved state reports failure");
	check(saveState() && saveState() && count(smmSavedStates)==2,"nested saves retain both snapshots");
	check(restoreState() && count(smmSavedStates)==1,"the inner snapshot restores independently");
	smmSavedStates[0].gear[$slot[hat]]=$item[astral chapeau];
	check(!restoreState() && count(smmSavedStates)==1,"missing saved gear stops restoration without discarding the snapshot");
	smmSavedStates[0].gear[$slot[hat]]=$item[none];
	check(restoreState() && count(smmSavedStates)==0,"unchanged logged-out state restores without game requests");
	string [int] firstGoals={"1 seal tooth"};
	string [int] otherGoals={"2 seal tooth"};
	check(!smmSameGoals(firstGoals,otherGoals),"equal-sized goal arrays are compared by contents");
	check(fullAcquireWithoutConfirmation(499,20,0,500,10000),"the default allowance covers a cheap batch");
	check(!fullAcquireWithoutConfirmation(500,1,0,500,10000) && !fullAcquireWithoutConfirmation(499,21,0,500,10000),"unit and total ceilings independently require confirmation");
	check(!fullAcquireWithoutConfirmation(1,1,0,0,10000),"zero disables implicit acquisition approval");
	check(fullAcquireWithoutConfirmation(1000,1,1001,0,0),"an explicit caller limit retains its authority");
	check(!isFightPage("You found a noncombat reward"),"a noncombat is not a fight");
	check(!isFightPage("You cannot get there anymore"),"an error page is not a fight");
	check(!isFightPage("<form action='choice.php'>choose</form>"),"a choice is not a fight");
	check(isFightPage("<form action='fight.php' method='post'>attack</form>"),"combat forms are recognised");
	check(isFightPage("<a href=\"/fight.php?action=attack\">continue</a>"),"combat continuation links are recognised");
	check(!isFightPage("fight.php is mentioned in an error"),"a bare filename in an error is not combat");
	PrioritySkillRecord [int] skills;
	PrioritySkillRecord [int] excluded;
	skills[0]=new PrioritySkillRecord($skill[Chest X-Ray],$item[Lil' Doctor&trade; bag],0,0,1.0,3,true);
	skills[1]=new PrioritySkillRecord($skill[Snokebomb],$item[none],0,0,2.0,2,true);
	PrioritySkillRecord selected=skillToUse(skills,$location[none],10000,excluded);
	check(selected.theSkill==$skill[Snokebomb],"unavailable top-priority gear does not hide the usable fallback");
	remove skills[1];
	check(skillToUse(skills,$location[none],10000,excluded).theSkill==$skill[none],"no usable enabling gear returns no recommendation");
	if (failures==0) print("PASS smmUtilsMechanicsTest: "+checks+" checks");
	else print("FAILED smmUtilsMechanicsTest: "+failures+" of "+checks);
}
