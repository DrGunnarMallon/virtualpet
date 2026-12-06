DESKTOP CATS - CATS FOLDER
==========================

Every picture in this folder is a cat. The file name is the cat's name:

    Snow.png    -> a cat called "Snow"
    Maple.png   -> a cat called "Maple"

Drop in a new sprite sheet and the cat shows up within a couple of seconds.
Delete or rename a file and the cats on screen follow along. Right-click a cat
and pick "Cats on screen" to choose which cats are out.

SINGLE-CAT SHEETS
-----------------
A grid of equally sized frames (any number of frames per row, e.g. 8 or 16),
on a transparent background (a plain single-colour background works too).
The cat faces RIGHT. One animation per row, in this order:

     1. Idle, sitting and blinking (frame 1 = the resting pose)
     2. Walking
     3. Running
     4. Sitting down (from standing)
     5. Sleeping (curled up)
     6. Jumping (crouch, take off, in the air, land)
     7. Playing with paws (on its back)
     8. Stretching
     9. Turning around (starts facing right, ends facing left)
    10. Climbing (the wall is on the cat's right)
    11. Scratching upwards (the wall is on the cat's right)
    12. Eating

Rows 1 and 2 are required. Rows 9-12 are optional; without them the cat just
does a bit less (flips instead of turning, jumps instead of climbing...).
Cats are scaled automatically so they all come out the same size.

TWO-CAT INTERACTION SHEETS
--------------------------
Name them after both cats with a "+":

    Maple + Snow.png
    Snow + Maple.png         (more sheets for the same pair are fine)
    Snow + Maple 2.png       (anything after the second name is ignored)

Both cats in every frame, eight rows in this order:

    1. Chase   2. Chase (the other way or the other chaser)   3. Play
    4. Play-fight   5. Greeting   6. Grooming   7. Grooming   8. Stare-off

Which cat is which, how they sit or stand, and which way a chase runs are
worked out from the picture, so either cat may be on either side.

If the built-in cats are all deleted, Snow and Maple come back the next time
the app starts.
