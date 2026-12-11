Aegis @VERSION@
================

Aegis is a Mac app for talking to an AI assistant that runs on its owner's
own server. This copy is for trying it out. You do not need a server or an
account to look around: demo mode fills the app with invented content.


Install
-------

1. Drag Aegis onto the Applications folder in this window.
2. Eject this disk image (the eject button beside "Aegis" in the Finder
   sidebar). You can delete the downloaded .dmg file afterwards.

Needs a Mac with Apple silicon (M1 or later) and macOS 15.6 or later.

The app is signed and checked by Apple (notarized), so it opens like any
other app. The first time, macOS asks whether to open an app downloaded
from the internet: choose Open.


Demo mode
---------

Open Aegis. It starts on its settings screen. Press "Try the demo" there.

Aegis fills with a made-up home screen and conversation. Nothing in demo
mode is real and nothing leaves your Mac: the app makes no network
connection in this mode. The demo lasts until you quit Aegis (Command-Q);
open it again and press the button to come back.

Things to try:

  - The home screen: three pages of tiles (Home, House and Desk) under a
    clock that does run from your Mac. Swipe sideways with two fingers, or
    click a page's name in the strip above the tiles. Home has weather, a
    calendar and a to-do list; Desk has markets and news. Click a tile's
    title to fold it; drag a tile onto another to move it; right-click a
    tile to move it to another page.
  - Home devices, on the House page: a tile of pretend lights, a switch, a
    thermostat, a lock, an alarm panel and some sensors. Tap them. Some ask
    you to confirm first, and the alarm asks for a code (any code works
    here). A scene and a script each have one button.
  - Views, beside Open canvas: three saved canvases that open at once.
  - Household, beside Views: shared notes and lists, and a message passed
    on by someone in the household.
  - The threads above the conversation: right-click one to rename, move,
    keep or archive it; ARCHIVED at the end lists threads put away.
  - Press Tab to open and close the canvas, the larger area the assistant
    draws on.
  - Command-plus and Command-minus change the text size. Command-0 puts it
    back.
  - The gear in the upper right corner (or Command-comma) opens the
    settings again.

The same demo can be started from the Terminal app, which is how to see it
with the canvas already open:

    open -a Aegis --args --demo


Without the demo
----------------

The settings screen also asks for a server address and an access token.
You only have those if the person who sent you this gave them to you.
Without them, the demo is all there is to see.

If you press the microphone control, macOS asks for permission to use the
microphone and speech recognition. You can say no; typing still works.


Remove it
---------

Quit Aegis and drag it from Applications to the Trash. Its settings are in
your home folder under Library/Containers/dev.aegis.mac, which you can
delete too.


Feedback
--------

Tell the person who sent you this what worked, what did not, and what was
confusing. A screenshot helps (Shift-Command-4, then drag over the part to
capture).
