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
