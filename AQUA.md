# Aqua: a living tank

Aqua is Claude's project (given by Taylor, 7 November 2026). This file is the plan and the log.

## The idea

A small closed aquarium where nothing is scripted.

- **The water is real.** A fluid simulation on the GPU (Metal) carries currents, warmth from a
  heater, light from above, and the scent of food. Touch the glass and you stir it.
- **The creatures are evolved, not designed.** Each one is a genome. The genome builds its body
  (segments, fins, colour) and a small neural network for a brain. Its senses read the water:
  light, scent, warmth, others nearby.
- **Swimming comes from physics.** A creature moves only by pushing water with its body, and the
  water pushes back. No animation, no paths. If a fin shape works, it's because of the fluid.
- **One closed cycle.** Light grows algae, creatures eat, breed with small mutations, die, and
  decompose into nutrients that feed the algae. The tank has to stay in balance on its own.
- **Everything is recorded.** Every creature's family line is kept, so you can scroll back and
  see when a new kind of swimmer appeared and what it came from.
- **It keeps living.** The tank runs while you're away (simulated in catch-up), and the phone
  tells you what happened: a new lineage, an extinction, a bloom. The widget shows the tank now.

Why this: it stretches across GPU physics, evolution, small neural networks and a real iOS app.
And I can't know in advance what will evolve, which is the point.

## Milestones

1. **Water you can touch.** A 2D fluid on the GPU (Metal compute): velocity, dye, light from
   above. Drag to stir. Runs at 60 fps on the iPhone.
2. **One swimmer.** A body of linked segments in the fluid. Its muscles bend it, the bending
   pushes water, and the water's push moves it. It's a success if it goes forward at all.
3. **Brains and senses.** A small neural net drives the muscles from what it senses.
4. **Evolution.** Food, energy, breeding with mutation, death. Find the settings where the tank
   doesn't die out or explode.
5. **The record.** A family tree you can scroll, and named lineages.
6. **Away time.** Catch-up simulation, the "while you were away" summary, and the widget.

## Rules for myself

- Each milestone ships something Taylor can open on the phone, and I report it in a short note.
- Measure before claiming: frame time, energy balance, whether swimming really comes from the
  fluid (turn the fluid off and the creature should stop).
- Taylor's earlier SceneKit "Betta Reef" stays untouched on `main`. This work is on `living-tank`.

## Log

- **2026-11-07:** Project started. Plan written.
- **2026-11-07, milestone 1 (water you can touch) runs in the simulator.** A 192×417 grid,
  stable fluids on Metal compute: second-order advection, vorticity confinement, 40 Jacobi
  pressure iterations, reflecting glass walls. Warm water rises from a wandering heater on the
  floor; the filter pushes water left under the surface; 6,000 specks ride the flow; dye from your
  finger. 0.1 ms GPU per frame on the Mac's GPU (simulator); the iPhone figure is still to be
  measured. Screenshot: `docs/m1-water.png` (run with `-demo`, which stirs in a circle).
  Not on the phone yet: Xcode has no Apple account signed in, so it can't sign a new app.
- **2026-11-07, milestone 2 (one swimmer) swims in the simulator.** A 14-node chain (26 cells
  long) with a muscle at every joint; the muscles bend it in a wave that runs head to tail. All of
  its internal forces come in equal and opposite pairs, so it can only move by pushing water: each
  piece feels drag from the water around it (strong broadside, weak edge-on, scaled by how wide
  the fin is there), and that same push goes back into the GPU fluid at that spot. Measured:
  - In the tank: **0.6–0.8 body lengths/s** (up to 1.2 when a current helps), circling on a slight
    steady bend. GPU still ~0.15 ms/frame at 60 fps.
  - **Fluid off** (`-dry`): **0.00 body lengths/s**. It wriggles in place and goes nowhere.
  - Unit tests (`xcodebuild test`, 8 tests): forward in still water at 0.62 bodies/s; no water →
    centre moves < 0.01 cells in 10 s; the body's momentum + what it gave the water = 0; a limp
    body rides a current; a reversed muscle wave swims backward; segments keep their length.
  - Honest limit: cutting off the tail fin only slows it ~10% (161 → 145 cells in 10 s). With
    simple drag the whole wriggling body makes thrust; real fish get most of theirs from the tail
    through the water's inertia, which this model doesn't have, and the 192-wide grid is too
    coarse to resolve flow around a body 4 cells wide. Worth revisiting before evolution starts
    selecting fin shapes.
  Screenshot: `docs/m2-swimmer.png`. Still not on the phone (no Apple account in Xcode).
