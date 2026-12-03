KoLUtils
=====
A collection of utilities for the online game Kingdom of Loathing.

Installation
----------------
Run this command in the graphical CLI:
<pre>
git checkout sachamm/KoLUtils
</pre>
Will require [a recent build of KoLMafia](http://builds.kolmafia.us/job/Kolmafia/lastSuccessfulBuild/).

Usage
----------------
To use the subroutines from this ASH file in the CLI, do this in the CLI:
<pre>
using smmUtils.ash;
</pre>

You can then call any subroutine in this file from the command line. For example:
<pre>
itemDescription (yellow rocket);
     NOTE this ^ space between the name of the subroutine and the parenthesis is important for some reason
</pre>

Subroutines without any params must be called without the empty parens (), e.g.:
<pre>
timeToRollover;
</pre>

To stop using this on the CLI, do:
<pre>
get commandLineNamespace
set commandLineNamespace =
</pre>
(if you have other files that you are "using", the first command will show them -- you'll
have to re-"using" them after resetting the name space)


Author
----------------
Sacha Mallais (ingame: TQuilla #2771003)
sachamallais@gmail.com

License
----------------
Licenced under CC BY 4.0
https://creativecommons.org/licenses/by/4.0/




# KoL Utils Manual

## Offline checks

Run `tests/run-tests.ps1 -MafiaJar <path-to-KoLmafia.jar>` with Java 21 or newer.
The suite uses a separate, logged-out `tests/.runtime` and never logs in. It
checks hatchling classification against Mafia data, positive combat-page
recognition, and skill selection when the highest-priority enabling gear cannot
be used. Test output and runtime files are ignored by Git.

`isFightPage` requires a combat form or continuation link; ordinary noncombats
and access errors are false. `is_hatchling` rejects `none` and uses the current
familiar database. `skillToUse` excludes unavailable enabling gear before
ranking, so a blocked recommendation does not hide a usable fallback.
`useMoMifNeeded` returns immediately after the day's milk use; otherwise it
acquires the required copy once and uses it through the Museum guard.

A very incomplete list of useful functions in this project.



## Code Utils

### assert

<pre>
void assert(boolean asserted, string abortString)
</pre>

Assert "asserted" is true, aborting with abortString if not.



## General KoL Utils

### timeToRollover

<pre>
timeToRollover;
</pre>

Prints the time until rollover in the CLI.


### isUnlocked

<pre>
boolean isUnlocked(location aLocation)
</pre>

Partially implemented. Returns true if the given location is unlocked and available to adventure in.
Does not check if the proper outfit is being worn -- or other preconditions -- just if it is theoretically possible
to adventure there.


### mmcd

<pre>
boolean mmcd()
</pre>

Maximizes the Monster Control Device to level 10 or 11, depending on which is available.


### fullAcquire

<pre>
int fullAcquire(item anItem, int target, int maxAcquireCost)
int fullAcquire(item anItem, int target)
int fullAcquire(item anItem)
</pre>

Acquire target amount of anItem, using all possible means including buying from the market (will confirm before buying).
Tries Hganks, the closet, folding it, creating it, and finally buying. Similar to retrieve_item(), but
with slightly different semantics around equipped items (fullAcquire won't unequip items and put them into your inventory
for example), and the buying.

`smm.fullAcquire.unitLimit` (default 500 Meat) and `smm.fullAcquire.totalLimit`
(default 10,000 Meat) control purchases that do not ask for confirmation. Both
costs must be strictly below their limits. The total covers only missing copies.
Set either limit to 0 to require confirmation unless the caller supplies an
explicit `maxAcquireCost`. Declining confirmation stops acquisition, including
the final `retrieve_item` fallback.


### saveState / restoreState

`saveState()` saves equipment (including empty slots), the active familiar and
its equipment, goals, mood, boombox song, CCS, battle action and autoattack.
`restoreState()` restores the most recent snapshot and returns whether all of
it matches. Use a pair inside one script/interpreter; snapshots do not persist
between script executions. Nested pairs use a stack. A failed restore retains
its snapshot for a retry and returns false. Restoration refuses a different
account or ascension, combat and choices, or missing gear, and disables automatic
purchases while restoring. A changed boombox song may need a remaining daily
switch. This cannot undo turns, spending, consumption or effect changes, and
does not save inactive familiars' equipment or arbitrary preferences.

### Familiar weight

`familiarBaseWeight(familiar)` reads XP weight; `familiarWeight(familiar)` adds
the current weight adjustment as an estimate for drop calculations. The old
`my_familiar_weight()` and misspelled `familarWeight(familiar)` remain compatible
aliases for base and adjusted weight respectively. Stat/equipment adjustments
belong in drop estimates and must not count toward XP training thresholds.

### accordionSongsActive

<pre>
int accordionSongsActive()
</pre>

Returns the number of AT songs being played.


### maxAccordionSongs

<pre>
int maxAccordionSongs()
</pre>

Max possible songs at the current moment.


### unequipAll

<pre>
void unequipAll()
void unequipAll(boolean unequipFamiliar)
</pre>

Unequip everything. unequipFamiliar defaults to true.


### nutrition

<pre>
int nutrition(item food_booze)
</pre>

Returns the expected adventure gain from consuming the given food or booze.


### isPPUseful

<pre>
boolean isPPUseful()
boolean isPPUseful(location aLocation)
</pre>

Returns true if at least one monster has a pickpocketable item at the given (or current) location.



## Item values (smmValue.ash)

<pre>
smmValue FantasyRealm mead, Rubee&trade;
</pre>

Prints what each item is worth in mall Meat and how that was derived. In scripts:
`import <smmValue.ash>` then `smmItemValue(item)` (or `smmValueOf(item)` for the method and reason).

Tradeable items use the mall price. Other items are valued through the conversions in KoLmafia's
data files (coinmaster and NPC shops, shop rows, crafting recipes, fold groups): a currency or
ingredient is worth the best mall-priced thing it turns into (Rubee = FantasyRealm tattoo kit / 10,000),
and an item that turns into nothing priced is worth what it costs to get (FantasyRealm mead = 100 Rubees).
Placeholder listings (100M+ Meat) and an exit over 3x the next-best exit is ignored.
Settings are listed at the top of the file.

Local development
-----------------
Edit scripts in this repository. On the development Mac, individual files in
both KoLmafia scripts directories are symbolic links to these source files,
so saved edits are immediately available in KoLmafia.

Do not install this same repository through KoLmafia Git or SVN on that Mac:
the updater can replace the development links. Other scripts can still update
normally. Commit and push here to publish changes; other installations can
install this repository with the Git command above.
