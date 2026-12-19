# Articulation icons

`articulations.png`, `articulations@1.5x.png` and `articulations@2x.png` hold the
articulation notation icons, one sheet per screen density. They come from
[Reaticulate](https://github.com/jtackaberry/reaticulate) by Jason Tackaberry, where
they are drawn from the [Leland](https://github.com/steinbergmedia/petaluma) music font
and released under the Apache License 2.0.

    Copyright 2017-2021 Jason Tackaberry

    Licensed under the Apache License, Version 2.0 (the "License");
    you may not use these files except in compliance with the License.
    You may obtain a copy of the License at

        http://www.apache.org/licenses/LICENSE-2.0

    Unless required by applicable law or agreed to in writing, software
    distributed under the License is distributed on an "AS IS" BASIS,
    WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
    See the License for the specific language governing permissions and
    limitations under the License.

## What is not here

Reaticulate's own sheet carries eighteen further icons -- the `alt-gypsy`, `alt-wave`,
`phrase`, `harp-pdlt`, `alt-x`, `sul-tasto-super`, `tremolo-harmonics-a`/`-b` and
`tremolo-slurred` family. Those are Copyright 2008-2021 Blake Robinson
(http://blake.so), used by Reaticulate with his permission, and **may not be
redistributed**. They are the last two rows of Reaticulate's sheet at each density, and
they are cropped off here: these files hold rows 1-10 only, 130 icons.

If you want those eighteen as well, they are Blake's to give, not ours.

## Layout

Each sheet is a 13 x 10 grid, read left to right and then top to bottom. The names, in
that order, are in `Articulation Scripts/Functions/articulation_icons.lua`, which is the
one place the grid is written down.

| file                       | cell    | sheet     |
| -------------------------- | ------- | --------- |
| `articulations.png`        | 32 x 28 | 416 x 280 |
| `articulations@1.5x.png`   | 48 x 42 | 624 x 420 |
| `articulations@2x.png`     | 64 x 56 | 832 x 560 |

The icons are white with an alpha channel, so they are drawn tinted rather than used as
they are.

## Icons that are files of their own

The sheet is full: thirteen across, ten down, and no room for a hundred-and-thirty-first.
Anything added after it is one PNG per icon, named for the icon, in one of two folders:

| folder                                  | what is in it                            |
| --------------------------------------- | ---------------------------------------- |
| `Icons/Extra/`                          | shipped here, so they are on every install |
| `<REAPER resource>/Articulation Icons/` | the user's own, which survive an update  |

A file is addressed by its name without the extension -- `Extra/portato-quarter.png` is
the icon `portato-quarter` -- which is the same string a map already carries for a sheet
icon, so nothing has to know which of the two a name came from. The user's folder is read
second and wins, so a shipped icon can be replaced without this file being edited, and a
file named after a cell of the sheet replaces that cell.

Draw them **32 x 28, or a whole multiple of it** (`64 x 56` is what the three here are),
white with an alpha channel like the sheet. A file is drawn into a box of the cell's shape
whatever it measures, so another proportion comes out stretched.

The web surface cannot reach into the scripts folder, so the script copies each of these
into `<REAPER resource>/reaper_www_root/articulation-icons/` and the page asks the web
server for one by name. That happens whenever the map is published, so an icon dropped
into either folder appears there without anything being installed by hand.

`Extra/con-sordino.png`, `Extra/normal.png` and `Extra/portato-quarter.png` are built out
of the sheet's own pixels -- the letters are cut from the captions on `articulations@2x.png`
and set again -- so the Apache 2.0 notice above covers them too.
