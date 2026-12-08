# i used an AI to fix a visual novel. the hard part was how i had to think, not what i had to know.

this is not a story about an audio bug. the audio bug is in [the repo](README.md)
if you want it. this is about how i actually work with an AI agent, because the AI
knew more than me at every single technical step, and i still had to drive. i want
to show you what driving looked like.

i spent two nights getting **Totono** (You and Me and Her: A Love Story) to run on
my M5 macbook. windows-only game, running through wine, running through rosetta. it
ran fine for hours. except one scene crashed. every single time.

![the crash dialog](assets/crash-dialog.png)

same spot, same error, every attempt. the "Call God" scene, the one i actually
cared about reaching.

## first decision: don't accept "it's too hard"

i didn't open with "fix this." i opened by being annoyed. people port Bloodborne,
rewrite editors in rust, get AI to migrate half of google. so my first question
wasn't *how do i fix the crash*, it was *why can them and not me?*

that question is the useful one. digging into it, the answer was boring and
freeing: the AI-assisted projects that work all have an **oracle**, a test suite or
a compiler that can tell the model "right or wrong" ten thousand times. the magic
isn't the model. it's having something that checks the guessing.

so i stopped treating this as "is this possible" and started treating it as "do i
have a way to check each guess." different problem. one i could actually work.

## second decision: make the AI tell me the truth, not what i want to hear

this is the part i think people get wrong with AI. it will happily make you feel
smart. it will patch and patch and sound confident. my job was to not let it.

more than once i cut it off. *stop fixing. just report.* when it ran something and
the scene still died, i didn't want a new patch, i wanted the honest status. later
in the project i caught it calling the game "running natively" when it absolutely
was not (it's wine on rosetta, nothing native about it), and caught it calling my
chip an M5 Pro when it's a base M5. small things. but if you let the small
overclaims slide, you end up believing a story that isn't true, and you debug the
wrong thing for days.

which is exactly what happened next.

## the two days i was confidently wrong

the scene logged `transform feedback not supported by device`. apple's metal GPU
genuinely lacks that feature. clean, obvious theory: it's a graphics bug. we chased
it hard. built an entire DXVK patch. binary-patched a DLL. it worked, mechanically.

the game crashed anyway. exact same address.

here's the decision that mattered, and it wasn't a technical one. the AI was ready
to keep refining the graphics fix. i was the one who had to stop and go: if we
changed the graphics and the crash didn't move one single byte, then the crash was
never in the graphics. that's not knowledge. that's just refusing to stay married
to an idea because i'd already spent two days on it.

## then i stopped guessing and measured

instead of trusting the scariest line in the log, we took one real measurement. a
single `WINEDEBUG=+loaddll` run mapped the crash address somewhere completely
different.

```
wine: Unhandled page fault on write access to 0EB04F4C at address 761BCA29

_FAudio_INTERNAL_Convert_S16_To_F32_SSE2:
    761bca20:  filds  (%edx,%eax,2)      ; load 16-bit sample
    761bca23:  fmuls  0x100290e8         ; * (1/32768)
>>> 761bca29:  fstps  (%ebx,%eax,4)      ; <-- CRASH: write past buffer
    761bca2f:  jne    761bca20            ; loop
```

not graphics. audio. two days of GPU theory ended in minutes, because i stopped
theorizing and asked for a number. measure before you argue.

## three fixes, three failures, 2am

knowing the cause is not fixing it. we had the right diagnosis and still threw
three fixes that all failed. re-encoded the one weird audio clip. 4x'd the buffer.
clamped the write. deploy, launch, walk to the scene, watch it crash, revert.
three times.

this is where you quit. three good ideas, three dead ends, middle of the night.
the reasonable move was sitting right there: just run that one scene in a windows
VM and move on with your life.

i didn't want the reasonable move.

## the decision that actually won

this is the one i'm proud of, and it's still not a technical move. after everything
failed, i didn't ask for a smarter patch. i asked a different question entirely:

*what if we stop trying to fix this thing, and change what's running it? can we
swap the wine version, or stop relying on bridgeplay altogether?*

that reframe was the whole fix. up to that point every attempt tried to repair the
broken audio engine. the moment the question changed from "how do i patch FAudio"
to "why am i using FAudio at all," the answer was obvious: don't. rip it out,
drop in microsoft's real xaudio2, done. no broken code on the path, no bug.

![the Call God scene, running on a mac](assets/call-god-scene.webp)

it ran. 1am on a tuesday, two nights deep, and the scene that beat me for days
just played.

## so here's how i actually think

if you want the shape of it, it's not "i'm stubborn." it's more specific than that:

- i don't accept the premise. "it's too hard" is a starting point, not an answer.
- i make the tools tell me the truth, even the unflattering version, especially the
  unflattering version.
- i don't stay loyal to an idea just because i spent time on it. if the evidence
  doesn't move, the idea is dead.
- i measure instead of argue.
- and when i'm fully stuck, i change the question instead of pushing harder on the
  same one.

the AI was smarter than me at every technical step. it read the disassembly i
couldn't, reverse-engineered the archives, found the exact instruction. but it
never once wanted to keep going, never got annoyed that the obvious answer was
wrong, never refused the VM at 2am. you still have to be the idiot too stubborn to
stop. it's the Linus Torvalds trait, just pointed at a dating sim instead of a
kernel. that part doesn't get automated yet, and i think it's the part worth having.

## the payoff

![Miyuki, finally](assets/miyuki-reunion.webp)

this is why any of it happened. not the engineering. her, and the rest of them. a
game i love, running on my own machine, past the wall that kept stopping me.

![28.5 hours](assets/steam-playtime.webp)

anyway. i've got flags to chase.

---

the technical writeup, the fix script, and the full debugging log (all 8 acts of
being wrong before being right) are in **[the repo](README.md)**. the heavy lifting
was done with Claude (opus 4.8). not affiliated with Nitroplus or JAST, i just own
the game and refused to play it in a VM.
