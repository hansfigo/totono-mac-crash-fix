# i used an AI to fix a visual novel. the hard part was being too stubborn to stop.

this is not a story about an audio bug. the audio bug is in [the repo](README.md)
if you want it. this is about what it actually looks like to fix something with an
AI agent, because the fixing part was never the hard part. the not-quitting part was.

i spent two nights getting **Totono** (You and Me and Her: A Love Story) to run on
my M5 macbook. it's a windows-only visual novel running through wine running
through rosetta, so it's held together with tape already. it ran fine for hours.
except one scene crashed. every single time.

![the crash dialog](assets/crash-dialog.png)

same spot, same error, every attempt. the "Call God" scene, the one i actually
cared about reaching.

## i didn't do the smart parts

let me be honest about the division of labor, because the honest version is the
interesting one.

the AI (Claude, opus 4.8, not even the current model anymore) did the things that
look impressive in a screenshot. it read disassembly. it reverse-engineered the
game's encrypted archive format and wrote a clean-room extractor. it found the
exact faulting CPU instruction. if you screenshotted any single moment of this, it
would look like the machine was carrying me. and it mostly was.

so what was i doing? i was the one deciding what to point it at. i was the one
going "that doesn't make sense, try something else." i was the one refusing to
accept the easy answer. that turned out to be the entire job.

## we spent two days being confidently wrong

here's the part nobody tells you about working with AI on a hard problem. it will
go very deep, very fast, on a wrong idea, if you let it.

the scene logged `transform feedback not supported by device`. apple's metal GPU
genuinely doesn't support that feature. so the theory was obvious and clean: it's
a graphics bug. we chased it hard. we built an entire DXVK patch for it. binary
patched a stock DLL. it worked, mechanically.

the game crashed anyway. exact same address.

the AI didn't catch that this meant the theory was dead. it was happy to keep
refining the graphics fix. i was the one who had to sit back and go "wait. if we
changed the graphics and the crash didn't move one byte, the crash was never in
the graphics." that's not a technical skill. that's just paying attention and
being annoyed enough to question the obvious answer.

## the pivot was one command

instead of guessing from the scariest line in the log, we took an actual measurement.
one `WINEDEBUG=+loaddll` run. it mapped the crash address to a totally different
place.

```
wine: Unhandled page fault on write access to 0EB04F4C at address 761BCA29

_FAudio_INTERNAL_Convert_S16_To_F32_SSE2:
    761bca20:  filds  (%edx,%eax,2)      ; load 16-bit sample
    761bca23:  fmuls  0x100290e8         ; * (1/32768)
>>> 761bca29:  fstps  (%ebx,%eax,4)      ; <-- CRASH: write past buffer
    761bca2f:  jne    761bca20            ; loop
```

not graphics. audio. the whole thing died on one float write, in wine's audio
engine. two days of GPU theory, ended in minutes by actually measuring instead of
theorizing. that lesson is the one i'll keep.

## then it didn't work three more times

knowing the cause is not the same as fixing it. we had the right diagnosis and
still threw three fixes at it that all failed. re-encoded the one weird audio clip.
4x'd the buffer. clamped the write. deployed each one, launched the game, walked to
the scene, watched it crash, reverted.

this is the part where you quit, normally. three good ideas, three dead ends, 2am.
the reasonable move is "just run that one scene in a VM and move on."

i didn't want the reasonable move. i wanted it to run on my mac.

## the fix was to stop fixing

every patch so far had tried to repair the broken audio engine. the actual answer
was to stop touching it and swap the whole thing out for microsoft's real xaudio2.
no more buggy code on the path, so no more bug. one set of DLLs.

![the Call God scene, running on a mac](assets/call-god-scene.webp)

it ran. 1am on a tuesday, two nights deep, and the scene i'd been stuck on just
played.

## what this was actually about

if there's a takeaway it's this. the models can guess ten thousand times. they can
read the disassembly you can't. but they don't want anything. they don't get
annoyed that the obvious answer is wrong. they won't refuse the VM at 2am because
refusing is beneath them.

you still have to be the idiot too stubborn to stop.

that's the part that doesn't get automated yet. it's the Linus Torvalds trait,
just pointed at a dating sim instead of a kernel. my contribution here wasn't being
smart. the AI was smarter than me at every technical step. my contribution was not
quitting, and noticing when we were wrong, and pivoting instead of pushing harder
on a dead idea. turns out that's enough to be worth something.

## the payoff

![Miyuki, finally](assets/miyuki-reunion.webp)

this is why i did it. not the engineering. her, and the rest of them. a game i love,
running native-ish on my own machine, past the wall that kept stopping me.

![28.5 hours](assets/steam-playtime.webp)

anyway. i've got flags to chase.

---

the technical writeup, the fix script, and the full debugging log (all 8 acts of
being wrong before being right) are in **[the repo](README.md)**. the heavy lifting
was done with Claude (opus 4.8). not affiliated with Nitroplus or JAST, i just own
the game and refused to play it in a VM.
