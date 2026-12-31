# AugKeeper

Plans augments for your equipment on Valhalla (Ashita v4): the Mog Garden treasure chests, with catalysts
bought on the auction house, and the dungeon augment chest, with Mog Pells from your bags, your bank or
the badge shop.

## Install

Copy the `addons/augkeeper` folder into your Ashita v4 `addons` folder, then in game:

```
/addon load augkeeper
/ak
```

"Check AH prices" also needs the **AuctionHistoryBridge** plugin (the one Auctioneer uses; not included).
Everything else works without it.

## Augment one item

1. Pick an unequipped piece of equipment. Tick "Show other bags" to pick one outside your inventory.
2. Pick up to four augments. Each shows its catalysts and how many you have
   (green: in your inventory, yellow: in another bag, red: not enough).
3. "Bring items to inventory" moves the item and catalysts from bags in reach.
4. Stand at a chest, press "Augment...", check the list and press "Confirm".

To strip an item instead, pick an augmented one and press "Remove augments (1 gil)...". It trades
1 gil (in the currency slot) and the item to any chest, after the same confirmation.

The addon sends one trade, only after you confirm it, and never repeats it.

## Plan a set

On the **Planner** tab, for as many of the 16 slots as you like:

1. Pick a slot, then any copy you own, worn or in a bag. Augmented copies are marked `[aug]` with what is
   on them. "Add worn gear" fills the empty slots with what you are wearing.
2. Pick up to four augments. "Add to plan" on the Augment tab does the same for the item picked there.
3. "Set up trade" puts the piece on the Augment tab. It only shows when the item is in your inventory
   and unequipped; "Move to inventory" brings it from another bag, and you unequip it yourself.

An item is optional: "Plan without an item" lets you choose augments first and "Add an item..." later.
"Remove item, keep plan" takes it off again.

Once the chest takes a piece it is marked done and leaves the shopping list. "Clear slot" empties one
slot and "Reset plan" all of them. Type a name and press "Save plan" to keep a plan; "Load" brings it
back and replaces the one on screen.

The bottom of the tab totals what the planned augments add, what is on the planned items now, and lists
every augmented item you own. The names come from DarkStar's augment table.

## Dungeon augments

On the **Planner** tab pick a slot, then either an item and "Dungeon pells", or "Plan without an item:
Dungeon pells". Choose the chest tier, pell
colour, set letter (each shows its effects), whether you want NQ only or NQ then HQ, and what the item
already has. A piece uses one system: Mog Garden augments or a dungeon set.

| Tier | Item level | Pells per step | HQ step also takes |
|------|-----------|----------------|--------------------|
| 2 | 20+ | 3 | Silver Mirror |
| 3 | 40+ | 6 | Riftsand |
| 4 | 60+ | 12 | Riftdross |
| 5 | 80+ | 24 | Riftcinder |

The **Dungeon** tab lists the pells and rift items the unfinished pieces need: in your inventory, in other
bags, banked, and still to buy.

- "Move from bags" moves them to your inventory.
- "Read bank" asks the Dungeon Provisioner what you have stored. It takes nothing out.
- "Return from bank..." takes out what is short, after you confirm the list.
- "Buy with badges..." buys the rest from the Dungeon Imperator, after you confirm the list and price.
  It never spends more than the limit you set, and it asks for the bank to be read first.
- "Bank all pells and items..." stores every stack of them in your inventory with the Dungeon Provisioner,
  after you confirm the list. Each stack is its own trade, so colours and items are never mixed.

**Get pells or HQ items without a plan:** pick Mog Pell or HQ item, which one, and how many, then "Get from
bank..." or "Buy with badges...". Use it to augment one or two items by hand.

Buying with badges, planned or not, asks twice: confirm the list, then confirm the badges to be spent.
(`/ak confirm` also has to be typed twice.)

**Augmenting at the Dungeon Augment Chest is done by hand.** "Sets still to apply" lists each item, the set
to choose and its effects; press "Mark done" on the Planner tab when you have applied it. The addon does not
trade to that chest.

Stand within 6 yalms of the NPC. While the addon talks to an NPC, leave its menus alone; it stops on
anything it does not expect. It never chooses "Convert to Badges".

## Buy the catalysts

The **Shopping** tab lists what the unfinished pieces still need, counting what you own in every bag.
Pieces marked done are left out; "Shop for them again" puts them back.

"Check AH prices" shows the last sale and the middle of the recent sales, for singles and stacks, with a
button to use that price as your highest. It needs the AuctionHistoryBridge plugin and buys nothing.
These are past sales: the game does not tell you what sellers are asking.

1. Press "Open auction house (@ah)", or use a counter, and stay there.
2. For each catalyst set the highest gil you will pay, per item or per stack. **No price, no bids.**
3. Set the budget: the most one run may spend. Without one nothing is bought.
4. "Buy everything short..." or "Buy one..." shows the order. Nothing is sent until "Confirm purchase".

With price steps on, each purchase bids a fifth of your highest price, then two fifths and so on,
and remembers the price that sold. You pay what you bid. With steps off it bids your highest price
once. A run never buys more than the order shows, never passes a price or the budget, stops if you
move, and never repeats an unanswered bid. It reports what could not be bought and why. Some
catalysts (orbs, for example) cannot be sold on the auction house at all.

- Mog Garden item level: Tier 1 any, Tier 2 20+, Tier 3 41+, Tier 4 61+, Tier 5 81+. DMG +2 is main hand only.
- Augmenting an augmented item replaces its augments.
- Two augments that use the same catalyst cannot go in one trade.
- A trade holds the item and seven catalyst stacks. Augments that would need more are greyed out.
- Chests are unlocked through the Perk NPC. The addon cannot see which you have unlocked.

Commands: `/ak`, `/ak confirm`, `/ak cancel`, `/ak stop`, `/ak icons`.

## Before you use it

- Buying spends your gil or badges and cannot be undone. Read the order before you confirm it.
- The dungeon sets come from a player-kept spreadsheet. Check a set in the chest's menu before choosing it.
- Augmenting replaces what was on the item, and the chest takes the catalysts.
- The augment and catalyst table comes from Valaugme. Try one cheap augment before a set.
- Valhalla's rules prohibit automated actions and modified packets. This addon sends trade, auction, item
  move, NPC talk and NPC menu reply packets for you; using it is your own risk.

## Tests

`py -3.11 addons/augkeeper/tests/run.py` (needs `pip install lupa`).

## Credits

Augment data from Valaugme (Windower) by Hando, modified by Surik: see `addons/augkeeper/LICENSE-Valaugme`.
Augment names come from DarkStar's `augments.sql`.

## License

GPL v3. The data taken from Valaugme keeps its BSD notice.
