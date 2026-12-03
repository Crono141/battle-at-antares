# Pastime: Battle to Orion

A vertical shooter for the waits in network games: pick its card on the waiting screen (or in the
title's Pastimes room) and fly your empire's cruiser, in your colour, through ten levels to the
Guardian of Orion, and past it. A work in progress.

It runs in the Godot build's own interface, Antares UI (ticking this turns the legacy interface
off). The pointer steers; leaving the play area sideways pauses it.

## Keys

None outside the game. In the game: the pointer steers, P pauses, Esc while paused leaves.

## Needs and conflicts

None. Any number of pastime packages can be enabled at once.

## Saves

Saves and network games don't record this package: the other players don't need it.

## Code

A pastime is a small Godot program (GDScript) that runs inside the game with the game's own
rights, as themes do. Enable pastimes from people you trust.
