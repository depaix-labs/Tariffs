# Tariffs

Price menus of any shape, and the `tariff` CLI to work them out.

- **Options** to any depth: a ladder picks one, add-ons pick any, a bundle takes all. Each option carries any measures (`sessions`, `weeks`, `visits`) and free data.
- **Schedules** set the slant of a row of options:

  | kind | price | parameters |
  |---|---|---|
  | `arithmetic` | `start + i·step` (equal upgrades) | start, step |
  | `twoPart` | `fixed + rate·q` (a fee plus a rate per unit) | fixed, rate |
  | `power` | `base·(q/q₀)^exponent` (a quantity discount below 1) | base, exponent |
  | `geometric` | `start·ratio^i` (equal relative steps) | start, ratio |

- **Pins** are prices or unit prices an option must have. As many pins as free parameters solve the schedule exactly; more fit it by least squares. A solved parameter can be rounded (`step: 50`), and the others are solved again around it.
- **Modifiers**: rounding (to a unit, up or down, or to an ending such as `…90`), VAT shown both ways, instalments by total, and surcharges (percent, add, total) applied in order.
- **Travel**: an amount per visit by zone (`travel`), added after surcharges and discounts. A zone without an amount is agreed each time.
- **Analysis**: unit price, against the entry rate, upgrade, relative step, marginal rate of the extra units, marginal ratio, top discount, spread.
- **Checks**: prices rise with size, unit prices don't rise, no combination of other options gives as many units for less, uneven steps, endings.
- **Sweep**: every combination of parameter ranges on a grid through the menu's own values, filtered by ending and validity.
- **Formulas**: an option's price as an equation over its measures, the buyer's inputs, the menu's `parameters` and `tables`, and the picked children. Every quote returns its steps, so a price explains itself.
- **Fit**: parameters, table entries or measures fitted to past prices (`observations`) by least squares, with rounding switched off while fitting.

## Formulas

```
round(clamp(base + bundle(price, overlap), floor, ceiling), 50) + lookup(travel, km)
weight * lookup(severity, level) * (1 + perOutcome * outcomes)
blocks(sessions, 3, 300, 4, 250, 200)
```

- Numbers (`1_000`), `'text'`, names, `+ - * / ^`, `< <= > >= == !=`, `&& || !`, parentheses.
- A name is, in order: an input of the pick, a measure of the option, an input of the selection, a parameter of the menu. Inside an aggregate, `price` is the picked option's price. Parameters give defaults that inputs override.
- Functions:
  - `min`, `max`, `clamp(x, lo, hi)`, `abs`, `sqrt`, `log`, `exp`, `pow`;
  - `round`/`floor`/`ceil(x, unit)`, `ending(x, 90)`, `if(c, a, b)`;
  - `lookup(table, key)`: a table by key, or by `steps` for a number;
  - `blocks(q, size₁, rate₁, …, rate)`;
  - over the picks: `sum(expr)`, `bundle(expr, d)` (sorted high to low, the j-th weighed d^(j−1)), `highest`, `lowest`, `count()`, `picked(id)`.
- An option with a formula prices its picks through it. An option without one adds its picks to its own price.
- A schedule prices the leaf children of its option. Name others (a package holding add-ons) in `rows`.

See [Examples/value.frame](Examples/value.frame).

## Costs

```
let costs = .{
    .formula = "hourRate * (prepHours + sessions * hoursPerSession) + sessions * (2 * km / speed * hourRate + 2 * km * perKm)",
    .hours = "prepHours + sessions * (hoursPerSession + 2 * km / speed)",
    .margin = 0.35,
};
```

Cost and hours are formulas over the same names as prices, plus `price` and `priceExcludingTax` (for fees on the price). `tariff show` adds cost, margin, its share of the price excluding VAT, the margin per hour and the floor price (the price that keeps `margin`, VAT added). The `marginFloor` check fails any price under its floor. A quote carries its margin, and `explain` traces it. `--set km=40` moves a parameter for one run.

Menus are `Codable`: a frame file (bindings are the menu's fields) or JSON. See [Examples/ladder.frame](Examples/ladder.frame).

## Plans

Memberships the BahnCard way: a fee per month, quarter or year buys a discount (on everything, or on options by id or `tags`), `grants` (access levels) and `allowances` for metered use (an included amount per period, then an overage price or a hard cap). A menu's `meters` price metered use without a plan; a meter left out is for members only.

`profiles` are kinds of buyer: what they buy and use in a year, and the plan they should find cheapest. `tariff plans` shows each plan's fee per year, its break-even spend, where a deeper discount overtakes a lighter one, and every profile's yearly cost under every plan. The `selfSelection` check fails when a profile would choose another plan than the one meant for it. A quote with `--plan` applies the discount after surcharges. See [Examples/membership.frame](Examples/membership.frame).

## Levers, buyer margins, thresholds

From *Confessions of the Pricing Man* (Hermann Simon):
- `tariff levers` takes a year of revenue and cost from the `profiles` (each weighed by `count`, on the plan it `expects`), adds `costs.fixed`, and shows what 1% on price, volume, variable cost and fixed cost does to profit. Price is usually the strongest lever. It also shows the volume a price change needs to keep contribution, −Δp / (m + Δp): at a 20% margin a 10% cut needs +100% volume.
- With costs, `tariff plans` adds each kind of buyer's yearly margin under each plan, metered use costed by `costs.meters`. The `buyerMargin` check fails a plan that serves the buyer who chooses it at a loss, which is the flat-rate risk.
- The `thresholds` check fails a price just over a psychological threshold: a change of the left digit (1010, 2050) or one in `thresholds.values`, within `thresholds.tolerance` (3%).

## Demand and the best price

An option's `demand` is a price-response curve: its yearly volume at a price (VAT included):
- `linear`: `a − b·p`;
- `elasticity`: `scale · p^(−elasticity)`;
- `logit`: `market / (1 + e^(steepness·(p − midpoint)))`, an S-curve of willingness to pay;
- `gutenberg`: `a − b·p − c·sinh(k·(p − reference))`, Simon's double-kinked curve, flat in a band around the reference price and steep outside it.

Give `points` (estimates: at this price, this volume a year) and the curve is fitted to them by least squares. Give `parameters` without points to use them as they are.

`tariff demand` shows, per option:
- the fitted curve and its error;
- now, the profit-maximising price, and the best price the menu's rounding allows, each with volume, margin per sale (price excluding VAT minus the cost formula at that price), profit and elasticity;
- the gain against now, and a profit curve around the best.

By default the search stays within the estimates (10% beyond either end), because a fitted curve says little outside them. `--range` widens it, and a best price at the edge is flagged. Without costs it maximises revenue. The sweep adds a profit column with `--sort profit`, which optimises a whole ladder. Options are treated as independent here; a menu `market` links them (below). See [Examples/demand.frame](Examples/demand.frame).

## Cannibalisation

`tariff demand` treats options as independent. A menu's `market` links them: a price change on one moves buyers to the others or to buying nothing.

- `kind = .choice`: a multinomial logit. Of `size` buyers a year, the share taking option i is e^(appeal_i − sensitivity·p_i) / (1 + Σ e^(…)), and the rest buy nothing. `scenarios` (prices of every option, and the volumes at them) fit `appeal`, and `sensitivity` and `size` too when they are left out. With a `sensitivity` given, one scenario (today's sales) is enough, and `--sensitivity` tries another value while keeping the scenarios' volumes.
- `kind = .crossElasticity`: each option's own `demand`, times (p_j / reference_j)^ε_ij for the other options (`cross`; ε > 0 for substitutes).

`tariff market` shows volumes and shares now (or `--price` what-ifs), each option's elasticity, and where the buyers a 1% rise loses go: to which option, and to nothing. Its best prices come two ways. "Each alone" sets every price for its own option's profit, as if the others didn't react. "Together" maximises the total. It also shows the best rounded combination and what ignoring the cannibalisation costs. With a market, the sweep's profit column uses it. See [Examples/market.frame](Examples/market.frame).

## Value capture

An option's `value` is a formula for what it is worth to the buyer, in money. It reads the same names as a price formula, plus `price`. The menu's `value` is the default for options without their own. Inside an aggregate over picks, `value` is each pick's value, so a programme can be worth `sum(value)`.

`tariff show` adds the value, the share the price captures (price ÷ value) and what the buyer keeps (value − price). A quote carries the same: its option's value, or the sum of its picks' values. The `valueCapture` check fails a price above its value, and a share outside `capture = .{ .low = 0.3, .high = 0.65 }` when the menu sets one. Simon's rule is that price follows value: above it nothing sells, and far below it money stays with the buyer.

## Menus by name

A menu can be named instead of given as a path: `tariff show pakketten` looks for `pakketten.frame` (or `.json`) in `.config/tariff/menus/` of every root that Frame's `Roots` reads: your home first, then each shared root in `~/.config/roots.frame`. So a team's synced folder can hold shared menus, and a private copy shadows a shared one. `tariff menus` lists them per root, along with iCloud files that aren't downloaded and sync conflict copies.

For another program, the `TariffMenus` product does the same: `MenuFile.load("pakketten")`, `MenuFile.list()`.

## tariff

```
tariff menus
tariff show Examples/ladder.frame
tariff show Examples/ladder.frame --variant discount
tariff show Examples/ladder.frame --pin small=290/unit --pin large=250/unit --round step=50
tariff show Examples/ladder.frame --kind power --pin 1=990 --pin 3=1990
tariff show --units 3,5,7 --set start=990 --set step=500 --vat 21 --instalments 3
tariff sweep Examples/ladder.frame --range start=890..1190/50 --range step=350..650/50 --ending 90 --sort ratio
tariff check Examples/ladder.frame --ending 90
tariff variants Examples/ladder.frame
tariff explain Examples/value.frame --option programme --pick separation:level=severe,outcomes=2 --pick pulling:level=noticeable,outcomes=2 --input km=10
tariff fit Examples/value.frame --param base --param overlap
tariff show Examples/ladder.frame --set km=40
tariff explain Examples/ladder.frame --pick medium
tariff plans Examples/membership.frame
tariff levers Examples/membership.frame
tariff demand Examples/demand.frame
tariff market Examples/market.frame
tariff market Examples/market.frame --price medium=1690
tariff sweep Examples/demand.frame --range start=790..1290/50 --range step=300..700/50 --sort profit
tariff explain Examples/membership.frame --pick verder --plan card25
```

Flags change the menu after its variant: `--set` a parameter, `--pin` (replaces the menu's pins), `--keep` a parameter from the pins, `--round` a solved parameter, `--kind`, `--units`, `--names`, `--measure`, `--vat`, `--instalments`.

## Tests

`sbm test` runs `t_tariffs` (Tests/).
