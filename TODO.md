# TODO

## Bike path and ramp onto Naito Parkway in Portland
North of Columbia Street, the bike path and ramp at the west end of the Hawthorne Bridge run together into a pile that nobody can ride through. It continues into curbs on Naito Parkway that can't be crossed.

- Places to look at are 45.51361,-122.67444 (ramp down to Naito, way 30260241) and 45.51431,-122.67447 (bridge paths across Naito, ways 150590784 to 150590786).
- The bike lanes along Naito are separate ways there, such as 1349770056 and 1161558136.

## Gray pitched roofs for houses
Assume that houses without a mapped roof have a gray pitched roof. Put this behind a project setting that is on by default, next to `openstreetmap/literal_buildings`.

- Mapped roof shapes and colors still win.
- The setting changes the finished tiles of the map server. Add it to `finished_format()` and raise `TWM_VERSION`.
