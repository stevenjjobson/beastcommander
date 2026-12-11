-- Pet abilities on WoW Forever, for the training window (Training.lua).
--   name     the English name (the key in saved data)
--   teach    the hunter's Beast Training spell for each rank, from the Forever client (1.60.1): IsPlayerSpell on it
--            tells whether you know that rank, and its name gives the ability's name in the client's language
--   fam      the families that can learn it (UnitCreatureFamily's English names); "all" = every family
--   trainer  bought from a pet trainer rather than learned by taming
--   r        each rank's { pet level, training points }; tp nil = not known yet
-- The game shows level and cost only for ranks you know. For the others these numbers follow the published tables
-- (Petopia Forever, wow-petopia.com/forever), and whatever Beast Training shows replaces them (saved in rankInfo).
-- Petopia lists 0 TP for Forever's new abilities (Dismember, Swipe, Web ...): left nil here until the game shows a cost.
local _, ns = ...

local ALL = "all"

ns.PetAbilities = {
    { name = "Bite", teach = { 17254, 17262, 17263, 17264, 17265, 17266, 17267, 17268 },
      fam = { "Bat", "Bear", "Boar", "Carrion Bird", "Cat", "Crocolisk", "Fox", "Gorilla", "Hyena", "Raptor", "Spider",
              "Tallstrider", "Turtle", "Wind Serpent", "Wolf" },
      r = { { 1, 1 }, { 8, 4 }, { 16, 7 }, { 24, 10 }, { 32, 13 }, { 40, 17 }, { 48, 21 }, { 56, 25 } } },
    { name = "Claw", teach = { 2980, 2981, 2982, 3667, 2975, 2976, 2977, 3666 },
      fam = { "Bear", "Bird of Prey", "Carrion Bird", "Cat", "Crab", "Raptor", "Scorpid" },
      r = { { 1, 1 }, { 8, 4 }, { 16, 7 }, { 24, 10 }, { 32, 13 }, { 40, 17 }, { 48, 21 }, { 56, 25 } } },
    { name = "Charge", teach = { 7370, 26184, 26185, 26186, 26202, 28343 }, fam = { "Boar" },
      r = { { 1, 5 }, { 12, 9 }, { 24, 13 }, { 36, 17 }, { 48, 21 }, { 60, 25 } } },
    { name = "Cower", teach = { 1747, 1748, 1749, 1750, 1751, 16698 }, fam = ALL,
      r = { { 5, 8 }, { 15, 10 }, { 25, 12 }, { 35, 14 }, { 45, 16 }, { 55, 18 } } },
    { name = "Dash", teach = { 23100, 23111, 23112 },
      fam = { "Bear", "Boar", "Cat", "Crab", "Crocolisk", "Fox", "Gorilla", "Hyena", "Raptor", "Scorpid", "Spider",
              "Tallstrider", "Turtle", "Wolf" },
      r = { { 30, 15 }, { 40, 20 }, { 50, 25 } } },
    { name = "Dive", teach = { 23146, 23149, 23150 }, fam = { "Bat", "Bird of Prey", "Carrion Bird", "Wind Serpent" },
      r = { { 30, 15 }, { 40, 20 }, { 50, 25 } } },
    { name = "Demoralizing Screech", teach = { 24424, 24580, 24581, 24582 }, fam = { "Carrion Bird" },
      r = { { 8, 10 }, { 24, 15 }, { 48, 20 }, { 56, 25 } } },
    { name = "Dismember", teach = { 1264937, 1264939, 1264970, 1264971, 1264972 }, fam = { "Crocolisk" },
      r = { { 12 }, { 24 }, { 36 }, { 48 }, { 60 } } },
    { name = "Dust Cloud", teach = { 1265907, 1265908, 1265909, 1265913, 1265911 }, fam = { "Tallstrider" },
      r = { { 12 }, { 24 }, { 36 }, { 48 }, { 60 } } },
    { name = "Furious Howl", teach = { 24609, 24608, 24607, 24599 }, fam = { "Wolf" },
      r = { { 10, 10 }, { 24, 15 }, { 40, 20 }, { 56, 25 } } },
    { name = "Lava Breath", teach = { 444680, 444682 }, fam = { "Core Hound" },
      r = { { 48 }, { 48 } } },
    { name = "Lightning Breath", teach = { 24845, 25013, 25014, 25015, 25016, 25017 }, fam = { "Wind Serpent" },
      r = { { 1, 1 }, { 12, 5 }, { 24, 10 }, { 36, 15 }, { 48, 20 }, { 60, 25 } } },
    { name = "Mine!", teach = { 1265059, 1265060, 1265061, 1265062, 1265064 }, fam = { "Bird of Prey" },
      r = { { 10 }, { 20 }, { 30 }, { 40 }, { 50 } } },
    { name = "Pinch", teach = { 1264745, 1264749, 1264750, 1264751, 1264752 }, fam = { "Crab" },
      r = { { 12 }, { 24 }, { 36 }, { 48 }, { 60 } } },
    { name = "Prowl", teach = { 24451, 24454, 24455 }, fam = { "Cat" },
      r = { { 30, 15 }, { 40, 20 }, { 50, 25 } } },
    { name = "Savage Rend", teach = { 1265831, 1265833, 1265834, 1265835, 1265836 }, fam = { "Raptor" },
      r = { { 12 }, { 24 }, { 36 }, { 48 }, { 60 } } },
    { name = "Scorpid Poison", teach = { 24641, 24584, 24588, 24589 }, fam = { "Scorpid" },
      r = { { 8, 10 }, { 24, 15 }, { 40, 20 }, { 56, 25 } } },
    { name = "Shell Shield", teach = { 26065 }, fam = { "Turtle" },
      r = { { 20, 15 } } },
    { name = "Sonic Blast", fam = { "Bat" },  -- (no Beast Training spell in the client data we have)
      r = { { 12 }, { 24 }, { 36 }, { 48 }, { 60 } } },
    { name = "Swipe", teach = { 1264727, 1264729, 1264730, 1264731, 1264732 }, fam = { "Bear" },
      r = { { 12 }, { 24 }, { 36 }, { 48 }, { 60 } } },
    { name = "Tendon Rip", teach = { 1265043, 1265045, 1265046, 1265047, 1265048 }, fam = { "Hyena" },
      r = { { 12 }, { 24 }, { 36 }, { 48 }, { 60 } } },
    { name = "Thunderstomp", teach = { 26094, 26189, 26190, 1264456 }, fam = { "Gorilla" },
      r = { { 30, 15 }, { 40, 20 }, { 50, 25 }, { 60 } } },
    { name = "Trickster's Dance", teach = { 1310617 }, fam = { "Fox" },
      r = { { 20 } } },
    { name = "Web", teach = { 1265887, 1265888, 1265890, 1265891, 1265892 }, fam = { "Spider" },
      r = { { 12 }, { 24 }, { 36 }, { 48 }, { 60 } } },

    -- From a pet trainer
    { name = "Growl", trainer = true, teach = { 1853, 14922, 14923, 14924, 14925, 14926, 14927 }, fam = ALL,
      r = { { 1, 0 }, { 10, 0 }, { 20, 0 }, { 30, 0 }, { 40, 0 }, { 50, 0 }, { 60, 0 } } },
    { name = "Great Stamina", trainer = true, fam = ALL,
      teach = { 4195, 4196, 4197, 4198, 4199, 4200, 4201, 4202, 5048, 5049 },
      r = { { 1, 5 }, { 12, 10 }, { 18, 15 }, { 24, 25 }, { 30, 50 }, { 36, 75 }, { 42, 100 }, { 48, 125 },
            { 54, 150 }, { 60, 185 } } },
    { name = "Natural Armor", trainer = true, fam = ALL,
      teach = { 24547, 24556, 24557, 24558, 24559, 24560, 24561, 24562, 24631, 24632 },
      r = { { 1, 1 }, { 12, 5 }, { 18, 10 }, { 24, 15 }, { 30, 25 }, { 36, 50 }, { 42, 75 }, { 48, 100 },
            { 54, 125 }, { 60, 150 } } },
    { name = "Arcane Resistance", trainer = true, teach = { 24495, 24508, 24509, 24510 }, fam = ALL,
      r = { { 20, 5 }, { 30, 15 }, { 40, 45 }, { 50, 90 } } },
    { name = "Fire Resistance", trainer = true, teach = { 24440, 24441, 24463, 24464 }, fam = ALL,
      r = { { 20, 5 }, { 30, 15 }, { 40, 45 }, { 50, 90 } } },
    { name = "Frost Resistance", trainer = true, teach = { 24475, 24476, 24477, 24478 }, fam = ALL,
      r = { { 20, 5 }, { 30, 15 }, { 40, 45 }, { 50, 90 } } },
    { name = "Nature Resistance", trainer = true, teach = { 24494, 24511, 24512, 24513 }, fam = ALL,
      r = { { 20, 5 }, { 30, 15 }, { 40, 45 }, { 50, 90 } } },
    { name = "Shadow Resistance", trainer = true, teach = { 24490, 24514, 24515, 24516 }, fam = ALL,
      r = { { 20, 5 }, { 30, 15 }, { 40, 45 }, { 50, 90 } } },
}
