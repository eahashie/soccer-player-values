# Are soccer players worth their price?

I wanted to see if I could predict what a soccer player is valued at from his age, position, stats, league, club and contract. Then I looked at who the model got most wrong, and why.

I play rec soccer, and I made this to practice what I learned in my machine learning course at Georgetown on data I picked myself.

## What I found

- The final model explains about 84% of the differences in value (on a log scale) for players it had never seen.
- It's still off by a lot for individual players. A typical miss is about 1.8 times too high or too low.
- With everything else the same, 500 more minutes goes with about 24% more value, and each extra year on a contract goes with about 14% more.
- Club matters a lot. Playing for a club that wins 10 percentage points more often goes with about 25% more value.
- Teenagers who play regularly have the highest typical value at every position except goalkeeper. That doesn't mean being 19 makes you valuable. Most teenagers don't get 900 minutes, so the ones in this data are already really good.

![Player value by age and position](plots/age.png)

## How the model got better

I started simple, looked at who the model got wrong, and added what I thought was missing. I compared the versions with 10-fold cross-validation. Lower error is better.

| Version | Error |
| --- | --- |
| 1. Age, position, minutes, goals, assists, league | 0.803 |
| 2. Added European minutes, national team caps, strength of teammates | 0.679 |
| 3. Added contract length | 0.655 |
| 4. Added how often the club wins, and split out more leagues | 0.581 |
| 5. Let goals count differently by position | 0.581 |
| Ridge, using everything in version 5 | 0.586 |
| Lasso, using everything in version 5 | 0.581 |

The first version said good players in smaller leagues were overpriced. It knew the league but not that they played for a top club. That's what led to versions 2 and 4.

Versions 4 and 5 tied. I used 5 because a goal from a defender isn't the same as a goal from a striker, but 4 would work just as well. Ridge and lasso didn't beat a regular regression.

On the 20% of players I held out, version 5 had an error of 0.591 and an R-squared of 0.844. I checked early versions on those same players a few times before I switched to cross-validation, so the real number could be a little worse.

![Model against actual value](plots/model_vs_actual.png)

## Who it gets wrong

The full lists are in `bargains.csv` and `overpriced.csv`. They only include players valued at 5 million euros or more.

I wouldn't sign anyone based on these lists. The mistakes have a pattern:

- **It goes too high on stars at dominant clubs.** It says Erling Haaland should be worth 644 million euros. Nobody in the data is valued above 200 million. It adds up his goals, his club and his league, and doesn't know that prices stop somewhere.
- **It still goes too low on good players outside the biggest leagues,** like players at Rangers, Celtic and Shakhtar.

The residual plot shows the same thing. The errors are centered around zero for most players, but the line drops for anyone the model puts above roughly 40 million euros. That's where it starts going too high. The diagonal stripes are there because Transfermarkt uses round numbers, so a lot of players share the same value.

![Residuals](plots/residuals.png)

It also can't see injuries, hype, or a big club wanting a player.

## The data

The data comes from [transfermarkt-datasets](https://github.com/dcaribou/transfermarkt-datasets). I used 4,122 players who played at least 900 minutes in the 2025/26 season.

- Values are from June 12, 2026. The dataset stopped updating in July 2026.
- These are Transfermarkt's estimates of a player's value, not his salary or what a club paid for him.
- Each player has one current club in the data, so someone who changed teams during the season gets one league for the whole year.
- I worked out how often clubs won from goals scored. Own goals aren't in the file, so a few results will be wrong.

## Run it

1. Download [the data](https://pub-e682421888d945d684bcae8890b0ec20.r2.dev/data/transfermarkt-datasets.zip) and unzip it.
2. Put the players and appearances files in the same folder as `soccer_analysis.R`. They're too big to keep here.
3. Install the packages with `install.packages(c("tidyverse", "glmnet"))`.
4. Run `soccer_analysis.R`. It saves the lists and the plots.

## What I'd do next

- Predict whose value will go up next season, with logistic regression and a decision tree
- Add stats from the season before
- Try a random forest, which might handle the biggest stars better

I used Claude to help write the code.
