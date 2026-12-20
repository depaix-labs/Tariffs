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
- **Analysis**: unit price, against the entry rate, upgrade, relative step, marginal rate of the extra units, marginal ratio, top discount, spread.
- **Checks**: prices rise with size, unit prices don't rise, no combination of other options gives as many units for less, uneven steps, endings.
- **Sweep**: every combination of parameter ranges on a grid through the menu's own values, filtered by ending and validity.

Menus are `Codable`: a frame file (bindings are the menu's fields) or JSON. See [Examples/ladder.frame](Examples/ladder.frame).

## tariff

```
tariff show Examples/ladder.frame
tariff show Examples/ladder.frame --variant discount
tariff show Examples/ladder.frame --pin small=290/unit --pin large=250/unit --round step=50
tariff show Examples/ladder.frame --kind power --pin 1=990 --pin 3=1990
tariff show --units 3,5,7 --set start=990 --set step=500 --vat 21 --instalments 3
tariff sweep Examples/ladder.frame --range start=890..1190/50 --range step=350..650/50 --ending 90 --sort ratio
tariff check Examples/ladder.frame --ending 90
tariff variants Examples/ladder.frame
```

Flags change the menu after its variant: `--set` a parameter, `--pin` (replaces the menu's pins), `--keep` a parameter from the pins, `--round` a solved parameter, `--kind`, `--units`, `--names`, `--measure`, `--vat`, `--instalments`.

## Tests

`sbm test` runs `t_tariffs` (Tests/).
