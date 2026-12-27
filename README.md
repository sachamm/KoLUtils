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


Goals
----------------
These utilities serve the goals in sachamm/KoL's [docs/aftercore-goals.md](https://github.com/sachamm/KoL/blob/main/docs/aftercore-goals.md): Meat and Museum rank, and completionism. A path that is not the best one for leaderboarding (Meat, Museum rank, or the fewest turns in an ascension) can still be worth taking when it serves another goal, such as completionism (Sacha, 2026-12-10). When such a path costs something, say what it costs and which goal it serves.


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
be used, plus acquisition limits, scoped restoration, daily counters,
FantasyRealm progress, banishes, outfit constraints and loot estimates. Each test
script prints a `PASS` line with its current check count. Add
`-TimeZone <IANA name>`, for example `-TimeZone Pacific/Auckland`, to repeat the
game-date checks away from your local time zone (this needs PowerShell 7; Windows
PowerShell 5.1 does not accept these names). CI runs the suite against the
KoLmafia release pinned in `.github/workflows/ci.yml`, in the runner's time zone
and in two others. Test output and runtime files are ignored by Git. These
checks do not establish live daily acceptance.

`isFightPage` requires a combat form or continuation link; ordinary noncombats
and access errors are false. `is_hatchling` rejects `none` and uses the current
familiar database. `skillToUse` excludes unavailable enabling gear before
ranking, so a blocked recommendation does not hide a usable fallback.
`useMoMifNeeded` returns immediately after the day's milk use; otherwise it
acquires the required copy once and uses it through the Museum guard.

A very incomplete list of useful functions in this project.

`endGameTurnsSpent(page)` parses a supplied raid-log snapshot without a request;
the no-argument form fetches it once. Hobopolis headings and logs are walked
together, so a missing log cannot shift another area's turns. Empty and unknown
headings are ignored, layout wrappers and attributes are supported, and
comma-separated counts are accepted. This intentionally
combines XPath section selection with text matching: Mafia's HtmlCleaner XPath
does not support sibling axes, and the turn counts are embedded in prose.
`isErrorPage` retains its short-circuit literal checks; replacing these few
native substring searches with a regex would add complexity without addressing
a demonstrated performance problem.

## Acquisition and daily resources

`saveAmount` honors the native Item Filters **Keep One** list, persisted under
` > singleton` in Mafia's `data/itemflags.txt`. A flag raises a zero reserve
to one; it never lowers an existing reserve. Other flag sections are ignored.
The file is read once per ASH invocation, so restart the script after changing
and saving the list in Mafia. This uses the persisted list because ASH exposes
no getter for Mafia's in-memory singleton list. Missing files add no overrides;
existing category defaults still apply. No flag file is written by this helper.

`fullAcquire` asks before expensive unbounded retrievals. The default implicit
allowance is strictly below 500 Meat per copy and 10,000 Meat for the missing
batch. Configure `smm.fullAcquire.unitLimit` and `.totalLimit`; zero disables
that allowance. An explicit caller ceiling keeps its existing meaning. Declining
the question stops before the retrieval fallback. Over-limit requests default
to **no**. All utility confirmations use `smmUtilsConfirm(question, defaultAnswer)`,
which returns the default immediately in a headless run and waits up to 60
seconds for an answer in an interactive session.

`collectNumberologyAdventures` uses the learned `skillLevel144` limit and
rechecks the recorded use after each successful result. `prepForYellowRay(psr)`
prepares only the selected source; the no-argument form selects one first.
`setBoombox` maps command names to actual songs and verifies the final song.
`ensureStillsuitEquipped` leaves an equipped suit alone and uses only an empty
slot on an owned inactive familiar, without switching the active familiar.
`isToteSwitchSafe` protects remaining tree, shirt and champagne charges.

## Overdrunk adventure sinks

`overdrunkSinks()` lists the ways to spend adventures while overdrunk, best
first. Every value is Meat per adventure, net of what the sink gives up, so a
caller must not subtract the wineglass's off-hand again.

- `smm.WineglassTurnValue`: your own value for a turn farmed with Drunkula's
  wineglass, **net** of the off-hand it displaces. It is used as it is.
- `smm.WineglassSlotValue`: what the displaced off-hand is worth a turn. It is
  taken off the default only: a farming turn at `valueOfAdventure`, else at
  `smm.TurnValue`. Unset, the cost is the best owned off-hand's Item Drop, Meat
  Drop and Familiar Weight less the wineglass's own, at `smm.ItemDropValue`,
  `smm.MeatDropValue` and `smm.FamiliarWeightValue` or the defaults KoL's
  `diet.ash` uses. Set it when the off-hand is worth more than those modifiers,
  as the Kramco Sausage-o-Matic is.
- `smm.BeachCombTurnValue` (default 1,000) and `smm.TrickOrTreatTurnValue`
  (default `smm.TurnValue`): the other sinks' values.

## Rufus quests and garbo

`getRufusQuest(choice)` takes the boss (1), artifact (2) or items (3) quest and
checks Rufus's own answer for each. An items quest is already finished when the
three items are held.

garbo cannot beat a Rufus boss, and Rufus has no way to drop a quest once it is
taken. Call `readyRufusQuestForGarbo()` before starting garbo, at the point where
the next quest would be taken. It takes an artifact quest if none is active, and
`postAdventure` then takes artifact quests instead of boss quests until rollover
(`_smm.rufusQuestChoice`). It returns false when an unbeaten boss quest is already
active: garbo would meet that boss, so beat it first. Without this call
`postAdventure` takes the boss quest, as before.

## Scoped state restoration

`saveState()` / `restoreState()` form a nested stack within one ASH interpreter.
They cover equipment (including empty slots), active familiar, goals, mood,
boombox, CCS, battle action and autoattack. A restore refuses an active encounter,
missing gear, or another account/ascension; automatic purchasing is disabled
during restoration. Failure retains the snapshot for retry. Successful restores
pop only the innermost snapshot.

This does not persist across scripts, undo spending or turns, or restore gear on
inactive familiars. Check the boolean result instead of assuming restoration
succeeded.

## Combat and value helpers

`PrioritySkillRecord.theFamiliar` is an optional required active familiar.
Selectors reject an inactive granting familiar and do not switch it implicitly.
The field follows the existing fields so shorter record constructors still work.
Native banish aliases, phylum records and requested locations are recognised;
rollover-only records do not expire at an assumed 500-turn day.

`monsterTotalMeatValue` includes incremental pickpocket value only when the
current character can steal. The six-argument overload accepts explicit stealing
eligibility and its bonus. Guaranteed ordinary loot is not counted twice;
exclusive steals are separate from normal drops. `smmPickpocketProbabilities`
uses Mafia's random check-order model. Conditional, accordion and bounty
mechanics are excluded, and legacy standalone pickpocket/hug reports retain
their approximate model.

`isPPOnlyUseful` tests actually appearing exclusive-steal targets. The
`pickpocketonomics` report includes owned locket copies and currently reachable
targets; its reachable-map overload avoids access checks for offline callers.
Native `can_adventure` can refresh quest state but this report never prepares a
zone or starts a fight.

`familiarBaseWeight` is XP weight; `familiarWeight` adds the current weight
adjustment as an estimate. Historical `my_familiar_weight` and `familarWeight`
remain compatible. `defaultSongs(context)` prioritises Meat in Meat moods,
experience in stat moods and items otherwise.

`perAdventureCost(location)` estimates active Asdon driving and relevant bumper
banishes with current priced fuel, plus the Oasis hydration overhead. Its
`float[string]` overload takes explicit named recurring rates. It is a sustained
combat estimate, not a complete daily spending forecast. Missing eligible fuel
returns an unavailable quote (`kMaxInt`) instead of a free cost.

`itemMPGained(item)` adds the native mean immediate recovery and mean effect
regeneration over its duration, preserving fractional averages. It is nominal
MP before caps, wasted regeneration or unmodelled restorative effects.
`costPerMPGained(item, price)` accepts a quoted price; it returns 0 for a
non-restorative and `kMaxInt` for a restorative with an unknown/nonpositive quote.
The existing one-argument form retains its best-estimate pricing behavior.

`ensure_not_beaten_up` reserves hot-tub soaks for the Slime Tube and other
scarce cleanses. It casts Tongue of the Walrus only when learned and affordable
with MP on hand, without triggering recovery purchases. `ensureNotBeatenUp`
returns whether the effect was actually removed; callers must check that result.

After an aftercore adventure, `followMoodBoombox` follows explicit Meat/item
moods with the corresponding track, respecting `_boomBoxSongsLeft` and skipping
an already-correct song. Unknown moods and an explicitly silent box stay as
they are. Set `smm.boombox.followMood=false` for manual track management.

`useZeroLovePotionIfNeeded` uses an inventory-owned Love Potion only when its
cached native code is explicitly zero and its Tainted Love Potion effect is
absent. Code zero is the beneficial version despite the effect's name. Unknown
and nonzero codes stay untouched, as does low-stat preparation for FantasyRealm.
Set `smm.lovePotion.autoUseZero=false` to manage the potion manually.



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
the final `retrieve_item` fallback. That fallback buys nothing priced above twice
the mall price (or the NPC store price when the mall has none), above the higher
of `maxAcquireCost` and the quoted cost plus 5% slop, or when the price is
unknown. It lowers `autoBuyPriceLimit` and clears `buyScript` for the retrieval,
and restores both on every exit.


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

If any of the five built-in data files it uses reads as empty, `smmValue.ash` prints a warning naming it.
This happens when KoLmafia is started through a Windows junction (#128): start it from its real folder.

Local development
-----------------
Edit scripts in this repository. On the development Mac, individual files in
both KoLmafia scripts directories are symbolic links to these source files,
so saved edits are immediately available in KoLmafia.

Do not install this same repository through KoLmafia Git or SVN on that Mac:
the updater can replace the development links. Other scripts can still update
normally. Commit and push here to publish changes; other installations can
install this repository with the Git command above.

The shared macro helpers, `smmListedMacroSkills` and `smmListedSkillMPCost`,
count each explicit skill command once (including numeric IDs and conditional
casts). They do not interpret loops or predict how often a branch executes.
Use them for straight-line setup budgets; repeating combat needs a separate
round budget.

The shared banish selector includes Monodent lightning: eleven daily charges,
one replaceable monster slot lasting until rollover, and the owned weapon
required. It charges the full configured turn value (at least one Meat of
modeled cost), follows ordinary free banishes, respects explicit lightning
reservations and excludes Gingerbread City. It does not count lightning as a
free runaway or assume eleven simultaneously active banishes. The native
`Sea *dent` source name is recognized when reading active banishes.
The guarded December 3 live inspection confirmed the owned weapon, eleven
remaining charges and a 4,500-Meat modeled paid-turn cost. A zero spending
budget refused the source without changing turns, adventures, Meat, MP,
weapon, familiar or lightning usage. No lightning was cast.

`burnMP` applies its MP limit to missing mood buffs as well as native burning.
With a limit it runs only explicit noncombat buff casts whose whole quantity
fits the surplus; other mood commands wait for ordinary mood processing.
`moodExecute(reserve)` exposes the same bounded behavior. The no-argument
`moodExecute()` and unlimited `burnMP(0)` retain native mood execution.
Bounded native burns temporarily clear and restore `lastChanceBurn`, whose
arbitrary CLI action could otherwise spend past the reserve. Native mood
switching itself does not execute triggers. The offline suite covers native
serialized triggers, quantities, unsafe commands and exact MP boundaries.

The resource planner also exposes `mp.current`, `turns.paid`, `organ.stomach`,
`organ.liver` and `organ.spleen` from current native character state. They are
unknown with zero capacity while logged out. These are current balances,
not promises of later recovery, turn generation or organ clearing. Workers
must declare costs and enforce reservations; registering a pool alone does
not intercept an arbitrary script or native consumption method. Observation
records net capacity changes, which can include changes to an organ limit.
Shared skill selectors honor explicit MP reservations, including skills with
no mapped daily-charge pool, and leave zero-MP alternatives available. Without
an active MP reservation they retain their existing eligibility behavior.
The guarded December 3 live check confirmed all five native balances and
temporary MP/adventure holds, including a blocked affordable buff. It
restored the ledger and owner without spending any gameplay resources.

Holds on `latte.refills`, `camera.copies`, `cinch.points` and `organ.spleen`
also reach the helpers that spend them. `refillLatteIfRequired` leaves held
refills alone and the latte banish then counts only what remains. A macro with
Back-Up to your Last Enemy is refused when it would use a held camera copy.
`sneakSkillData`, `chooseSneakSkill` and `canSneak` treat held Cinch and
spleen as spent, but still offer the free daily pill. An owner's own holds never
block it. Skills with no duration are compared by their whole cost.

The Museum guards follow the keep-or-sell answers of sachamm/KoL (KoL#599) for
the few items that have one. While `smm.IR.keepOrSell` is `true`,
`smm.IR.museumKeepTo.<item ID>` set to `none` lets every copy be sold or used,
and `ten` reserves only the copies the top ten still needs. KoL's spending step
writes the setting. Without it both guards keep their own rule.

Shared consumption helpers (`museumSafeEat`, `museumSafeDrink`,
`museumSafeOverdrink`, `museumSafeChew` and `consume`) check the full quantity
against other owners' stomach, liver and spleen holds before consumption or
helper preparation. `smmRPItemCosts` supplies native positive organ sizes;
`smmRPAllowedUses` checks several pools without multiplying large costs.
Absent a hold, native eligibility and deliberate overdrinking behave as before.
`smmRPUseSkill` and `use_skill_if_needed` honor MP and mapped daily-source
holds. Monodent lightning also checks its paid-adventure cost. These checks
apply at the shared helper boundary; direct native calls need their own gate.

All shared direct casts now pass through `smmRPUseSkill`; its native overload
shapes are preserved, including the single-skill response page used for
encounter-limit checks. Mood and MP burning preserve external MP holds.
`executeScript` also fences explicit macro skills: full straight-line setup
costs must fit, and an MP check immediately precedes each cast on the server,
including repeated casts. Repeated/subroutine daily-charge macros with an
external hold are refused because their use count is unbounded. Conditional
branches are priced conservatively. Unknown skill expressions refuse under
applicable holds. Without holds macro text is unchanged. Direct native macro
submission outside this helper is outside this boundary.

Logged-out validation passes 204 utility mechanics checks, including repeated
MP casts, shared daily charges and unchanged caller snapshots.

Banish costs now use Mafia's native banisher metadata, including paid turns
for Batter Up, Patriotic Screech, Monodent lightning and Heartstone. Asdon fuel,
fury, Snokebomb charges and ring charges are shared pools. `banish.slot.<skill
id>` is an exclusive reusable overwrite permission: reserve its one unit to
protect that banisher's existing FIFO monster/phylum records from another
owner, and explicitly release it when finished. This is source ownership,
not invented ownership of a particular native FIFO entry; finishing a worker
does not silently release the permission.

Expiry calculations use native post-cast durations and each target's own
record. A different target's newer record cannot extend a banish, and an
expired first record cannot hide a later active one. The implementation follows
[Mafia's banisher metadata](https://github.com/kolmafia/kolmafia/blob/main/src/main/java/net/sourceforge/kolmafia/session/BanishManager.java).
The utility suite passes 217 checks on both current r29502 and pinned r29462.

Museum-safe creation now prepares owned ingredient chains explicitly, with
cycle/depth and batch-overflow guards. Every intermediate and final recipe
rechecks its complete inputs against Museum reserves; a newly made collectible
intermediate may be retained instead of being consumed by an upgrade. Automatic
mall/NPC/coinmaster/closet/storage/shop/stash sourcing and `buyScript` are disabled
for the chain and restored in `finally`. Missing base inputs or recipes with no
ordinary ingredient data refuse rather than delegate acquisition. Creation
still uses native recipe quantities conservatively; this is stock protection,
not an economic optimizer for every crafting method. The offline utility suite
now passes 222 checks, using an injected settings boundary because logged-out
Mafia does not retain user preference writes.

Cooler Yeti XP is now a shared `yeti.xp` pool. Owners can hold XP for another
consumer; the diet's preparation checks that spendable balance before selecting
a menu option. This pool is unknown while logged out, like other character
resources.

Nested lease settlement now excludes consumption already observed by child
workers, including children with the same owner. Each lease snapshots a
per-epoch observation counter; its final resource delta releases only the
unattributed remainder. Refills and unknown states retain conservative holds
rather than manufacturing negative use. Nested leases still finish in stack
order. Four regression cases bring the utility fixture to 226 checks.

Combat macros submitted through `executeScript` now preflight item use as well
as skills. The parser counts straight-line and Funkslinging uses together;
conditional branches are conservatively counted. Only inventory above cached
Museum reserves and earmarks may be consumed. Unknown ranks cannot spend their
copies, repeated consumables with protected stock need a bounded worker, and
owned reusable tools remain usable. No Museum request or acquisition occurs in
the combat gate. This does not intercept native or external macro submissions.
Seven new parser/allocation cases bring the utility fixture to 233 checks.
Tools are exempt when Mafia marks them `reusable` or `combat reusable`
(`smmMuseumMacroToolReusable`), so a held-back seal tooth stays usable while a
held-back consumable such as a Louder Than Bomb is still refused
([#99](https://github.com/sachamm/KoLUtils/issues/99)).

The banish planner now compares complete explicit horizons. `SmmRPBanishNeed`
provides a named monster, horizon and valued benefit; `SmmRPBanishSource`
provides current duration/charges, cast price, overwritten-record opportunity
cost and native resource costs. Every candidate charges repeated casts across
the horizon while holding the source's one overwrite permission once. Sources
compete across targets in the same bounded solve, and other owners' holds apply.
No refill, future cooldown recovery or speculative setup capacity is generated.

`smmBanishSources(prices)` adapts currently castable, equipped, mapped native
monster banishers. Explicitly valued per-cast and displacement prices are
required, including intentional zeroes. Phylum-overlap benefits and unmapped
preparatory consumption are excluded. The scope is one concurrent assignment
per source for a bounded block; it does not optimize arbitrary future FIFO
replacement schedules. The utility fixture passes 238 checks on current r29502
and pinned r29462, including the duration-assignment greedy trap.

Neither banish solver accepts a target a banish cannot hold on
([#119](https://github.com/sachamm/KoLUtils/issues/119)).
`smmRPBanishImmunity(monster)` is the one check: `boss`, `NOBANISH`, or
`Shadow Rift` for any monster of a Shadow Rift location, taken from KoLmafia's
location data because it flags no immunity on them. `smmRPBanishCandidates`
keeps each refused target as one ineligible action, so reports name it;
`smmRPBanishRefusals(needs)` lists them so a caller can stop before solving.
`smmRPReservePlan` returns false when a refused target is in the model and the
plan is empty or would drop or reduce one of the owner's holds. An empty plan
without refusals still releases them. `smmBTSolve` returns an invalid plan whose
error and appended `refused` map name every refused target.

The underwater helper now exposes `familiarBreatheWaterTurns(familiar)` so a
planner can distinguish an intrinsically aquatic familiar from a short-lived
breathing effect. The legacy boolean helper keeps the same semantics. The
utility suite passes 239 checks, including full-horizon intrinsic breathing.

Callers can install the interpreter-local `smmAcquisitionBuyAdapter` typed
callback `(int quantity, item it, int limit) -> int purchased` for cooperative
purchase enforcement. `newAcquire`, `fullAcquire`, finished-item retrieval,
Museum replenishment, store deficits, specials and Asdon fuel purchases then
use explicit policy buys without an implicit sourcing fallback. Owned moves
remain allowed; the callback handles the exact remaining deficit and may refuse
or partially fill it. Install/restore it in `try/finally`; nested callback
reentry refuses. Empty adapters preserve standalone behavior. The main daily
runner supplies a shared-budget/average-price policy and clears it for plain
garbo. Asdon fueling now retains the purchased item's identity through the
request, protects Museum stock and stops on no fuel progress. The mechanics
fixture passes 244 offline checks.

While the preference `smm.workshed.scheduledVisitor` holds the item id of the
installed workshed (set by sachamm/KoL's workshed visit scheduler, #123), the
automatic Asdon refuels and drives and the automatic cabinet consult leave it
alone: `ensureAsdonMartinFuel` returns false without buying, fuelling or
aborting, the drive helpers drive nothing, the bumper and missile are not
offered and `canConsultColdMedicineCabinet` is false. An empty preference or
one naming a workshed that is not installed changes nothing.

`smmBanishTimeline.ash` adds a bounded pure forecast for explicit timed banish
opportunities, native FIFO queues, expiring records and overlapping phyla.
It compares normalized encounter returns, models free and paid cast timing,
protects other owners' holds, and retains an ordered replayable plan. Initial
outside-block retained values and complete stable encounter forecasts must be
supplied; no game actions or future capacity are invented. `smmBTNativeSource`
reads supported native queue/type/duration/reset metadata. The main repository
provides the read-only `resources banish-timeline` command and input schema.
The native Asdon bumper waits for its existing banish to expire before another
cast. Supplied sources may opt into the same rule with the appended
`SmmBTSource.wait_for_expiry` flag; shorter constructors keep ordinary FIFO
overwrite behavior.

Supplied resource and reservation identifiers must be valid, and known physical
capacity and hold amounts must stay between zero and one billion. Malformed
inputs refuse before spendable-capacity arithmetic, so a negative hold cannot
manufacture turns. Unknown optional capacity remains unavailable.

`smmRPMarginals` computes the loss from removing one unreserved unit by
reoptimizing the whole competing plan. Economic and collection-objective deltas
are separate. Both searches must establish an optimum; incomplete competing
values/capacities and unmodeled resources remain unknown. The function copies
physical resource records and never changes reservations. The main resource CLI
and daily audit expose this model-derived report. The mechanics suite passes
260 offline checks.

`smmResourcePreparation.ash` forecasts complete ordered free preparations before
an economic block. Shared inputs, capped outputs, explicit opportunity costs and
owner holds constrain each alternative; preparation and allocation share a
search bound. Future supplies never mutate physical resources or reservations.
`smmRPNativePreparations` models already-equipped bat-wing MP rests using native
remaining uses and maximum MP, requiring an explicit known opportunity price.
The main `resources setup-plan` command is read-only and requires observation
and replanning before future capacity can be spent. Paid or collection-financed
setup needs a separate model. The utility fixture passes 268 offline checks.

Spacegate energy reads require a native terminal energy count or the native
undialed form. Unreadable/access-error pages remain unknown and abort rather
than manufacturing 20 turns or exhaustion from cached coordinates. Six terminal cases cover these reads.

The shared Lucky helpers expose four guaranteed simple item rewards and their
quantities. Selection excludes locked/unsupported zones and preserves explicit
Oasis hydration work. The main route and incidental redirects share this table;
no arbitrary historical quest values become automatic destinations. Eight cases cover selection and quantities.

`smmAcquisitionCraftAdapter` is an interpreter-local `(quantity,item)->boolean`
preflight for owned-input crafting. It runs before ingredient preparation and
immediately before native creation, rejects callback reentry, and restores its
guard on exit. Empty adapters preserve standalone behavior. Scoped crafting
also disables automatic box-servant repair alongside sourcing preferences.
The main daily interpreter installs a known-free-method policy; plain garbo
clears both cooperative adapters. The mechanics fixture passes 288 checks.

Mumming uses native costume IDs and exact per-familiar modifier expressions.
It skips unavailable familiars/trunks and costumes already used elsewhere,
checks native costume/familiar receipts and unchanged turns, adventures, cash
and MP, and refuses unexpected encounter boundaries. The main breakfast
wrapper restores its original familiar on every exit.
The integrated planner accepts named banish hold pools as aliases of the native
`banish.slot.<skill id>` overwrite permission. A hold through either API protects
the entire source from another owner; native FIFO queue positions are not
independent reservable objects. Skill costs use the canonical permission once.
Allocation also treats named banish pools and their native slot names as one
capacity. Competing actions cannot allocate it twice through different spellings;
duplicate spellings within one action are refused. Supplied alias snapshots use
the lowest known capacity, and any unknown alias keeps that permission unavailable.
Plan reservations are recorded under the canonical native slot name.
The live snapshot gives both names the same reusable overwrite permission;
unequipping a granting item does not release protection of an existing banish.
Cast eligibility is checked separately. Marginal quotes include competitors
under either name and remove one unit from their shared physical balance.
`smmRPSolveFundedPrepared` extends staged forecasts to explicit cash and paid-turn
setup, keeping the original free-only entrypoint strict. A paid preparation
needs known existing `meat.current`, separately funded `budget.setup`, and paid
turn capacity; forecast proceeds never replenish them. `opportunity` includes
all setup costs and must cover at least cash plus paid turns at the turn value.
Collection mode charges full setup opportunity loss and downstream negative
goal actions against one budget. Every priced setup names a modeled beneficiary,
and the downstream solver must actually select that goal. This conservative
financing model does not spend money or infer an account's allowance.

`SmmRPPlan.feasible` distinguishes a valid but infeasible required-goal model
from a successful empty plan. Required-goal fingerprints cannot be reserved as
unconstrained physical plans. Intermediate prefixes may be infeasible until a
later setup supplies their capped resources. All stages share the search bound.
The mechanics fixture passes 379 checks, including 25 funded/constraint cases.
Recovery requests are absolute MP targets: `restoreAllMP` now requests maximum
MP rather than only the missing amount. `smmRestoreMP` never buys restorers: with
or without the cooperative purchase callback it restricts native recovery to
configured, physically owned, wholly unreserved consumable potions. Reusable
daily tools, organ consumption, rests and unknown services do not acquire an
implicit spending grant. Automatic sourcing, box repair and purchase scripts are
scoped off; only the known repository recovery hook may remain delegated. `smmRestoreOwnedMP` is the same function under an explicit name.

Success requires the requested MP and unchanged cash/turns/adventures. Scoped
settings and the reentry guard restore on every exit. Unknown or partly protected
stock is held rather than letting native recovery choose an unbounded batch.
This is a boundary for cooperative repository calls, not arbitrary external
scripts or KoLmafia's independent recovery. The current fixture passes 399
checks on r29462 and r29502, including 20 recovery contract/scope cases.
Owned MP recovery validates the raw `nunsVisits` counter against its native
states `0` through `3` before allowing the free Nuns source. Missing, malformed,
overflowing or out-of-range values exclude visits even when no planner hold
exists; they cannot be converted into a fresh three-visit allowance.
Cooperative consumption now requires finished inventory through the acquisition
callback before entering native use/eat/drink/overdrink/chew. A refused buy cannot
fall through to native sourcing. Zero quantities are refused. Magical sausages
declare one `food.sausage` daily use despite their zero fullness; other owners
can reserve the remaining allowance independently of physical stock.

`smmRPCastAdapter` optionally prepares each individual cast. The daily caller
uses owned MP only and refuses unmodeled Meat fees; escalating costs are reread
between casts. Both public cast overload families honor it; empty adapters keep
standalone behavior. Legacy healing now estimates missing HP, uses actual skill
costs, checks holds and available MP before every cast, and stops on failed or
non-progressing healing. Default MP request zero applies the configured trigger
and target. The expanded fixture passes 416 checks on r29462 and r29502.

Native MP setup forecasts now combine already-equipped bat rests, available
fratboy nuns visits in normal unrestricted mode, and a physically owned Oscus
soda. Each source needs a supplied known opportunity price, known remaining
charges and current MP. Nuns restore 1,000 MP per visit and soda 250 MP, following
[Mafia's recovery source](https://github.com/kolmafia/kolmafia/blob/main/src/main/java/net/sourceforge/kolmafia/moods/MPRestoreItemList.java).
The fifteen maximum alternatives occupy separate source stages, respect holds,
and cap physical and route MP without changing either snapshot. Daily charge
costs also cover License to Chill and the eternal car battery. The expanded
fixture passes 441 checks on r29462 and r29502.

`readyCinch` now refills only usable Cinch above other owners' holds, and
preserves reservations on the shared `rest.free` pool. Each rest must confirm
one free-rest charge and increased Cinch with unchanged cash, turns, adventures
and epoch. Refused, stalled, untracked or unexpectedly costly rests stop after
one request. Invalid/impossible targets and absent equipment cannot waste
rests. The fixture passes 462 checks on both supported revisions, including
21 rest-progress, budget, reservation and interruption cases.

The generic `consume` helper now uses the same cooperative finished-inventory
check as the Museum consumption wrappers before optional milk or Ode setup.
Food and spleen batches that cannot fit refuse before acquisition or preparation,
and capacity, holds, inventory and epoch are rechecked afterward. The check
preserves native drink/overdrink confirmation behavior. Newly funded Museum
replacement copies are not acquired a second time during preparation. The
fixture passes 470 checks on r29462 and r29508, including full-organ rejection
and policy refusal before milk/Ode.

Capacity uses Mafia's current `fullness_limit() - my_fullness()`, matching
[`EatItemRequest.maximumUses`](https://github.com/kolmafia/kolmafia/blob/4838933/src/main/java/net/sourceforge/kolmafia/request/EatItemRequest.java).
Both supported jars have `_distentionPillUsed` but no `distentionPillActive`
preference; native distention-pill use refreshes character status. The guard
therefore uses the refreshed capacity without inventing an extra fullness
allowance beyond what native eating accepts.

Native preparation feasibility uses the guaranteed 200 MP from Oscus soda,
rather than its 250-MP average. An owned eternal car battery adds a separate
45-MP minimum stage, with an explicit opportunity price and unreserved daily
charge. These match Mafia's [200–300 and 45–55 restore ranges](https://github.com/kolmafia/kolmafia/blob/4838933632865fa6c467b69533848db656035ec0/src/main/resources/data/restores.txt).
The sixteen available alternatives remain within the solver's existing bound;
building the forecast never consumes or reserves them. The mechanics fixture
passes 483 checks on r29508, including minimum-roll feasibility and battery
ownership, pricing, holds, daily exhaustion and MP cap cases.

The old `postAdventure` familiar-minigame notice was removed from the central
TODO at Sacha's direction on December 5. Its original imported comment named
neither a familiar nor a completion condition; repository history and native
source searches did not establish an implementable notification.

License to Chill now has its own owned-stock preparation stage, spending the
unreserved `mp.chill` charge at an explicit opportunity price. It promises MP
up to the current maximum, capped at the preparation model's one-million-MP
gain bound for unusually large characters. Its other rewards are not credited
to the MP forecast. The existing daily worker already uses it as a full restore;
the December 5 session also records the 32,156-MP refill from 293/32,449 MP.
At that checkpoint, the five sources required at most seventeen alternatives;
the model accepted seventeen and refused eighteen with its total node limit.
The expanded mechanics fixture passes 493 checks on r29462 and r29508.

## GitHub task tracking

Use [the backlog issue index](.github/BACKLOG_ISSUES.md) to find existing work and its original source entries. GitHub issues track ownership and execution status; search open and closed issues before opening a duplicate.

## Express Card MP forecast

The native setup menu includes an inventory-owned **Platinum Yendorian Express
Card**, using the shared `mp.pyec` daily pool (`expressCardUsed`) and item-use
cost. The native snapshot requires unrestricted aftercore, physical inventory
and a valid unused daily flag. Unknown capacity/current MP, full MP, missing
inventory or a missing/unknown/negative opportunity price excludes the choice.
Accessible, closeted, purchasable and clan-stash cards are not borrowed or retrieved.

Supply `mp.pyec` in the existing price map explicitly, including a justified zero.
Its opportunity price must account for spending the multi-benefit daily charge
now rather than later, including effect-extension and zap-reset timing. The
forecast credits only MP, never invented economic value for those other effects.
A different owner's hold protects the daily charge through both preparation and
cooperative item-use gates; the same owner can use its own hold.

The optional `express-card` stage forecasts a full restore capped by native maximum
MP, the route MP reserve and the model's one-million-MP gain bound. Its daily
charge is simulated once; no use, acquisition, stash request, zap or reservation
mutation occurs. The appended `SmmRPNativeMPState.pyec` field preserves existing
shorter record constructors. All six native sources need at most **18** alternatives;
19 are refused and the caller's total node limit and funded/free-only rules remain.

Source contract: [KoLmafia r29508 restores](https://github.com/kolmafia/kolmafia/blob/4838933632865fa6c467b69533848db656035ec0/src/main/resources/data/restores.txt),
[native recovery eligibility](https://github.com/kolmafia/kolmafia/blob/4838933632865fa6c467b69533848db656035ec0/src/main/java/net/sourceforge/kolmafia/moods/MPRestoreItemList.java)
and [daily-use handling](https://github.com/kolmafia/kolmafia/blob/4838933632865fa6c467b69533848db656035ec0/src/main/java/net/sourceforge/kolmafia/request/UseItemRequest.java).
This is one bounded adapter under [#25](https://github.com/sachamm/KoLUtils/issues/25);
remaining adapters and live acceptance retain their own scope and gates.

## Magical sausage MP forecast

The native setup menu includes inventory-owned **magical sausages** as the
`magical-sausage.N` stage (order 6). Each sausage spends one unit of the shared
`food.sausage` daily pool (`_sausagesEaten`, 23 per day) and is credited its
guaranteed 999 MP from KoLmafia's restore data. It has zero fullness, so no
stomach capacity is charged. Quantities stop at the smallest of the unreserved
daily allowance, finished inventory stock and the count that reaches native
maximum MP, so the adapter adds at most **23** choices. Each restore is capped
at native maximum MP, the route MP reserve and the model's one-million-MP gain bound.

Supply `food.sausage` in the existing price map as the explicit per-sausage
opportunity price, including a justified zero. A missing, unknown, negative or
out-of-model price grants nothing. So do unknown capacity or current MP, full MP,
no inventory sausages, any challenge path (path diets can forbid the sausage),
non-eating characters and restricted or logged-out state. A different owner's
hold excludes those units through both the forecast and the cooperative eat
gate; the holder keeps its own access. Casings, meat paste, Kramco grinding,
closet, storage and Mall stock are never crafted, pulled or bought. No eating
or reservation change occurs. With all eight native sources the menu needs at
most **42** choices (`kSmmRPPrepChoiceLimit`). One more is refused, and the
caller's total node limit and funded/free-only rules still apply.

Source contract: [KoLmafia r29508 restores](https://github.com/kolmafia/kolmafia/blob/4838933632865fa6c467b69533848db656035ec0/src/main/resources/data/restores.txt)
and [fullness](https://github.com/kolmafia/kolmafia/blob/4838933632865fa6c467b69533848db656035ec0/src/main/resources/data/fullness.txt).
This is one bounded adapter under [#25](https://github.com/sachamm/KoLUtils/issues/25).

## Free rest MP forecast

The native setup menu includes free rests (`rest.free`, `timesRested` against
`total_free_rests()`) as stage 8, with up to ten quantities. Each rest credits
a guaranteed amount: the current dwelling's own `Base Resting MP`, never above
KoLmafia's native resting total or 100 MP. KoLmafia r29508 values a free rest
at `KoLCharacter.getRestingMP()` for the campground. That total is base resting
MP, scaled by `Resting MP Percent` and plus `Bonus Resting MP`, with the
dwelling's modifiers included. A rest at the Chateau or Distant Woods Getaway
tent, which the `rest` command tries first, is valued at 125 MP. For the tent
that is an average: 9,358 tent rests in session logs from 2025 and 2026 each
restored 100–150 MP, so the forecast promises at most 100
([#113](https://github.com/sachamm/KoLUtils/issues/113)). Percent, bed and
variable bonuses are never credited. A dwelling without native base MP, an
out-of-range modifier, a challenge path (several have no campground) or a
limit mode grants nothing.

Supply `rest.free` in the price map explicitly, including a justified zero.
The free-rest pool is shared with the `readyCinch` refill guard, so a Cinch hold
on rests excludes them from another owner's setup; the holder keeps its access.
Bat-wing rests keep their own `bat.rest` stage. The forecast caps physical and
route MP and the one-million-MP gain bound. It never rests, acquires or changes
reservations. Free-rest Cinch conversion is out of scope. The preparation bound
`kSmmRPPrepChoiceLimit` rises by ten, from 42 to **52**. One more choice is refused.

Source contract: [`getRestingMP`](https://github.com/kolmafia/kolmafia/blob/4838933632865fa6c467b69533848db656035ec0/src/main/java/net/sourceforge/kolmafia/KoLCharacter.java#L2468-L2476),
[free-rest minimum](https://github.com/kolmafia/kolmafia/blob/4838933632865fa6c467b69533848db656035ec0/src/main/java/net/sourceforge/kolmafia/persistence/RestoresDatabase.java#L171-L186),
[125-MP Chateau/tent value](https://github.com/kolmafia/kolmafia/blob/4838933632865fa6c467b69533848db656035ec0/src/main/java/net/sourceforge/kolmafia/moods/MPRestoreItemList.java#L147-L158),
[rest destination order](https://github.com/kolmafia/kolmafia/blob/4838933632865fa6c467b69533848db656035ec0/src/main/java/net/sourceforge/kolmafia/textui/command/CampgroundCommand.java#L22-L42)
and [dwelling modifiers](https://github.com/kolmafia/kolmafia/blob/4838933632865fa6c467b69533848db656035ec0/src/main/resources/data/modifiers.txt).
This is one bounded adapter under [#25](https://github.com/sachamm/KoLUtils/issues/25).

## Sip Some Sweat MP forecast

The native setup menu includes **Sip Some Sweat** casts from equipped designer
sweatpants as the `sip-sweat.N` stage (order 9). Each cast spends 5 points of the
shared `sweat.points` balance (`sweat`, 100 maximum), the same pool that
Sweat Out Some Booze draws 25 points from, and is credited exactly 50 MP. Casts
stop at the smallest of twenty (100 sweat), the unreserved sweat divided by five
and the count that reaches native maximum MP. Each restore is capped at native
maximum MP, the route MP reserve and the model's one-million-MP gain bound.

KoLmafia has no restore entry, fixed sweat cost or daily limit for this skill.
`classskills.txt` lists only `nc,heal` with a zero MP cost, `restores.txt` and
`dailylimits.txt` omit it, and `UseSkillRequest` reads the sweat spent from the
"You get N% less Sweaty." response. As Sacha approved on
[#106](https://github.com/sachamm/KoLUtils/issues/106), the 50 MP and 5-sweat values
come from the KoL wiki's skill data, corroborated by autoscend's restore logic.

Supply `sweat.points` in the price map as the explicit opportunity price **per
sweat point**, including a justified zero, so one cast costs five times that
price. A missing, unknown, negative or out-of-model price grants nothing. So do
unknown sweat or current MP, fewer than five sweat, full MP, a limit mode, unequipped
sweatpants, a missing skill and restricted or logged-out state. A different
owner's sweat hold excludes those points from the forecast; the holder keeps
its own access. No skill is cast and no
reservation changes. The preparation bound `kSmmRPPrepChoiceLimit` rises by
twenty, from 52 to **72**. One more choice is refused.

Source contract: [KoL wiki Data:Sip Some Sweat, revision 783723](https://wiki.kingdomofloathing.com/index.php?title=Data:Sip_Some_Sweat&oldid=783723)
("Restore 50 MP", cost 5 Sweat), KoLmafia r29508 [skill data](https://github.com/kolmafia/kolmafia/blob/4838933632865fa6c467b69533848db656035ec0/src/main/resources/data/classskills.txt#L1000),
[daily limits](https://github.com/kolmafia/kolmafia/blob/4838933632865fa6c467b69533848db656035ec0/src/main/resources/data/dailylimits.txt#L200)
and [sweat cost parsing](https://github.com/kolmafia/kolmafia/blob/4838933632865fa6c467b69533848db656035ec0/src/main/java/net/sourceforge/kolmafia/request/UseSkillRequest.java#L2173-L2181).
This is one bounded adapter under [#25](https://github.com/sachamm/KoLUtils/issues/25).
