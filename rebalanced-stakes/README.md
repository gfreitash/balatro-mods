# Rebalanced Stakes

This mod aims to provide a more engaging and balanced difficulty curve for Balatro's higher Stakes, particularly addressing the often-criticized `-1 Discard` penalty of the vanilla Blue Stake. As acknowledged by LocalThunk, that modifier could feel overly punishing and have limited the viability of bigger size poker hands; this mod offers an alternative approach while that change is pending in the vanilla game.

> **Disclaimer:** AI generated code. Full disclosure after the features description

## How It Works
Instead of introducing entirely new harsh mechanics early on, this mod shifts existing shop Joker limitations (Perishable, Rental) to earlier Stakes (Blue and Orange, respectively). The Gold Stake is then redesigned to offer a distinct economic and endurance challenge.

## Key Features
Stakes are cumulative (each Stake applies all previous effects), so each
restriction below is *introduced* one Stake earlier and then keeps applying
from there on.
- **Blue Stake (Stake 5):**
    - Removes the `-1 Discard` penalty
    - Perishable Jokers now start appearing in the shop pool *(effect moved from vanilla Orange Stake)*
    - Perishable Jokers become negative when they expire alongside being debuffed

- **Orange Stake (Stake 7):**
    - Rental Jokers now start appearing in the shop pool *(effect moved from vanilla Gold Stake; Perishable Jokers keep applying from Blue Stake)*

- **Gold Stake (Stake 8):**
    - Adds the economy rework instead of a new shop Joker restriction *(Rental Jokers keep applying from Orange Stake)*:
    - Two significant new challenges:
        - **Increased Interest Threshold:** You now need **_$6_** (up from **_$5_**) to earn each dollar of interest.
        The interest cap scales accordingly (_$30_ -> _$60_ -> _$120_) so you can still gain up to _$5_, _$10_ _(Seed Money)_ and _$20_ _(Money Tree)_
        - **Increased Run Length:** The Final Ante required to win is increased to **Ante 9** _(up from Ante 8)_

## AI Disclosure

This mod uses AI generated code. I respect people that position themselves against AI usage due to all issues it ensues and I don't want anyone feeling deceived. Now on why I use it, it is mostly so I can alocate my free time to other more important stuff in my life.

That said, I still strive for a minimum of code quality. I still drive the implementation details, review the generated content, manually test the changes and from time to time redo some of the sloppy work that survived.

## Installation
1. **Requirements**: [Steamodded](https://github.com/Steamodded/smods) and [Lovely](https://github.com/ethangreen-dev/lovely-injector) (mod managers install both automatically)
2. **Recommended**: Install from [Thunderstore](https://thunderstore.io/c/balatro/p/Riosodu/Rebalanced_Stakes/) using the Thunderstore Mod Manager or r2modman
3. **Manual**: Download the latest release and extract its contents into a new folder inside your Balatro `Mods` directory (e.g. `Mods/Rebalanced_Stakes` on Windows: `%appdata%\Balatro\Mods`) — do not extract directly into the `Mods` root

## Design Notes
The goal is a smoother ramp-up of difficulty, without limiting the hand types you can play while also having a challenging final stake that tests your economic management and run longevity rather than just adding more restrictions.

*Note: On gold stake, instead of the interest rework, at first I tried removing the rewards of big blind. Turns out it was an even more awful experience than -1 discard. The greatly reduced money income coupled with rental jokers was just brutal.*

## Support
Suggestions and feedback are welcome! Let me know what you think of the rebalanced progression.
