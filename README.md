# cybersyn2-extension

A Factorio mod that adds a **Statistics** tab to the manager window of [Cybersyn 2](https://github.com/project-cybersyn/cybersyn2).
The tab shows how busy your train network is, starting with a ranking of the stations that receive the most deliveries.
It is for players who want to find the busiest stations and bottlenecks in their network.

It also cleans up the **Unmatched** column of the Inventory tab, so that it shows only items that are really missing.

## What the Statistics tab shows

- Stations ranked by the number of deliveries they received, busiest first (top 50).
- For each station: a minimap, its name, the number of received deliveries and its share of all completed deliveries. Click the minimap to show the station on the map.
- Items delivered to each station. The number on an item says how many deliveries brought it, the tooltip adds the total amount. Items of a different quality are listed separately.
- Totals for the network: completed deliveries, stations that received any, and deliveries in progress.
- A choice of period: last hour, last 10 hours, or everything recorded.

Only completed deliveries are counted, failed ones are not. Stations that have been removed stay in the ranking and are marked as removed.

## Unmatched column

When no provider can serve a request, Cybersyn 2 lists every item the station is short of, even items that are in stock. This mod hides an item if the stations that can supply it have enough to cover the shortage. Networks, quality and loads already promised to other deliveries are taken into account.

- An item stays visible if there is some stock, but less than the station needs.
- If several stations request an item, it stays visible as long as at least one of them cannot get it.
- Requests with the reservation type **Dump** are not shown, because such stations only take what is left over. An item that an ordinary station is missing too stays visible, and its number still includes the dump requests.
- A hidden item can still be waiting, for example until the station needs enough of it for a whole delivery.
- Only the display changes, not how Cybersyn 2 plans deliveries.

To show Dump requests again, turn off *Hide "Dump" requests in the Unmatched column* in Settings > Mod settings > Per player. Every player has their own choice, and it takes effect within 2 seconds.

## Requirements

- Factorio 2.1 (base 2.1.12 or newer)
- Cybersyn 2, version 0.6.3 or newer

## Good to know

- Counting starts when the mod is added to a save. Deliveries from roughly the last 15 minutes before that are included, because Cybersyn 2 still remembers them.
- Items are counted since version 0.3.0. After an update from an older version, items are filled in for deliveries of roughly the last 15 minutes. Cybersyn 2 does not remember older ones.
- The ranking is refreshed every 2 seconds while the tab is open.
- The mod can be removed from a save at any time. It adds no items, entities or other game content. The save only holds its statistics and a small list for the Unmatched column, which the game drops together with the mod.
- Cybersyn 2 has no API for adding tabs, so this mod changes its window from outside. A Cybersyn 2 update that changes the manager window may break the tab or the Unmatched column.

## Automated tests

The test runs the mod together with Cybersyn 2 in a real, headless Factorio (`--test-scenario`). You need Windows, PowerShell 7, and the `cybersyn2` and `0-things` mods downloaded as zip files.

```powershell
pwsh tests/run.ps1 -FactorioPath "C:\Program Files (x86)\Steam\steamapps\common\Factorio"
```

If your mods are not in `%APPDATA%\Factorio\mods`, add `-ModsPath <folder>`. The script exits with code 0 when everything passes and 1 when a check fails. It works in a temporary folder, so your saves and settings are not touched and the game can stay open.

The [scenario](tests/testmod/scenarios/statistics/control.lua) checks that:

- the tab appears in the manager window and survives redraws and tab switches,
- deliveries are counted for the right station and failed ones are left out,
- items are counted per station, including fluids and quality,
- data from version 0.2.0 still works,
- the Unmatched column hides only items that are in stock, including after redraws,
- renamed and removed stations are shown correctly,
- clicking the minimap shows the station on the map,
- counting continues after Cybersyn 2 is shut down and restarted, which resets its delivery ids.

Deliveries and requests are simulated, no trains run. Mods cannot raise real GUI events, so the test calls the event handlers through small [hooks](tests/hooks) added only to the temporary copies of both mods. Headless Factorio also does not draw the window, so check in the game how the tab looks and that all tabs of the manager can be switched.
