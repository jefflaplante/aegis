# The exercise drawings

`Packages/AegisShared/Data/exercises.guide` holds how each of the 148
standard exercises is done and what it works. It is a resource of the two
iPhone/iPad apps (project.yml) and is read by the `AegisAnatomy` module.
This folder makes it.

    node borders.cjs PAGE THREE borders.json   # only after a change to the figure or its tracing
    python3 pack.py PAGE borders.json REPS/internal/store/catalog.go \
        ../../Packages/AegisShared/Data/exercises.guide

`PAGE` is the folder the drawings were designed in: the rebuilt figure
(`body.glb`, `body.json`), the baked movements (`motions.json`,
`motions.bin`) and the page that traces the standing figure
(`index.html`, `trace.js`). It is not in this repository; it is kept with
the project's files under `exercise-anatomy/all-144`, with the scripts
that pose the figure (`sets/*.ts`, `bake.sh`) and the checks for clipping,
contact and form. The traced curves, and the page changed to hand them
over (`window.__t`), are in `exercise-anatomy/app`. `THREE` is a copy of
three 0.187.

- Names come from reps' catalog, and packing stops when one has no
  drawing. After an exercise is added there, pose it, bake, pack.
- The moving figure is drawn in shaders, never traced from frame to
  frame: traced lines tremble.
- The front and back views are traced once and are fixed curves.
- The figure is rebuilt from human-muscle-rig (CC BY 4.0), itself from
  BodyParts3D (CC BY 4.0). `exercises-NOTICE.md` ships beside the file,
  and the apps show the credit under the drawings.
