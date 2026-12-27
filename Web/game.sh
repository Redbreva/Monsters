# What BBCGameKit/Web/web.sh needs to know about this game.
NAME=Monsters
ART=(Art RetroArt SpriteBankData MonsterFrames)   # the source files that draw the artwork, besides Atlas.swift
USES=(MonsterFrames)                              # of those, the ones the game itself reads: how many frames each animation has
PORT=8131                                         # where ./web.sh serve puts it on this Mac
