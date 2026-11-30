local addonName, NS = ...
if type(NS) ~= "table" then
    NS = {}
end
NS.Data = NS.Data or {}

NS.Data.PassiveOrder = {
    "forgemaster_whetstone",
    "arcane_tome",
    "ley_resonator",
    "hallowed_plate",
    "zephyr_charm",
    "gale_boots",
}

NS.Data.Passives = {
    forgemaster_whetstone = {
        id = "forgemaster_whetstone",
        name = "Blacksmith's Tempered Edge",
        description = "+12% weapon damage per rank. Evolves Twin-Fang Sweep.",
        maxRank = 5,
        stat = "might",
        perRank = 0.12,
        evolvesWeapon = "ranger_cleave",
        icon = "Interface\\Icons\\INV_Hammer_04",
        color = { 0.90, 0.45, 0.25, 1.0 },
    },
    arcane_tome = {
        id = "arcane_tome",
        name = "Kirin Tor Spellbook",
        description = "-7% weapon cooldown per rank. Evolves Wracking Shadow Bolt.",
        maxRank = 5,
        stat = "cooldownMult",
        perRank = -0.07,
        evolvesWeapon = "shadow_volley",
        icon = "Interface\\Icons\\INV_Misc_Book_09",
        color = { 0.55, 0.65, 0.98, 1.0 },
    },
    ley_resonator = {
        id = "ley_resonator",
        name = "Shen'dralas Ley-Resonator",
        description = "+12% attack area & radius per rank. Evolves Ley-Ward Totems.",
        maxRank = 5,
        stat = "areaMult",
        perRank = 0.12,
        evolvesWeapon = "earthbind_orbit",
        icon = "Interface\\Icons\\INV_Jewelry_Talisman_07",
        color = { 0.35, 0.92, 0.65, 1.0 },
    },
    hallowed_plate = {
        id = "hallowed_plate",
        name = "Silver Hand Breastplate",
        description = "+1 Armor per rank against contact & bolts. Evolves Hallowed Consecration.",
        maxRank = 5,
        stat = "armor",
        perRank = 1,
        evolvesWeapon = "consecrated_hammer",
        icon = "Interface\\Icons\\INV_Shield_04",
        color = { 0.95, 0.80, 0.35, 1.0 },
    },
    zephyr_charm = {
        id = "zephyr_charm",
        name = "Aetherion Storm-Charm",
        description = "+25% XP-gem & pickup magnet radius per rank. Evolves Wildhammer Chain Lightning.",
        maxRank = 5,
        stat = "pickupRadiusMult",
        perRank = 0.25,
        evolvesWeapon = "storm_chain",
        icon = "Interface\\Icons\\Spell_Nature_AbolishMagic",
        color = { 0.40, 0.85, 1.00, 1.0 },
    },
    gale_boots = {
        id = "gale_boots",
        name = "Windshaper Gale-Treads",
        description = "+10% movement speed per rank. Evolves Zephras Wind-Glaive.",
        maxRank = 5,
        stat = "moveSpeedMult",
        perRank = 0.10,
        evolvesWeapon = "tempest_glaive",
        icon = "Interface\\Icons\\INV_Boots_05",
        color = { 0.45, 0.95, 0.82, 1.0 },
    },
}

NS.Data.Pickups = {
    xp_small = {
        id = "xp_small",
        name = "Azure Ley-Shard",
        kind = "xp",
        icon = "Interface\\Icons\\INV_Misc_Gem_01",
        color = { 0.25, 0.68, 1.00, 1.0 },
    },
    xp_medium = {
        id = "xp_medium",
        name = "Verdant Soul-Gem",
        kind = "xp",
        icon = "Interface\\Icons\\INV_Misc_Gem_01",
        color = { 0.30, 0.95, 0.48, 1.0 },
    },
    xp_large = {
        id = "xp_large",
        name = "Nordrassil Essence Crystal",
        kind = "xp",
        icon = "Interface\\Icons\\INV_Misc_Gem_01",
        color = { 0.95, 0.45, 0.95, 1.0 },
    },
    heal = {
        id = "heal",
        name = "Crimson Alchemist Draught",
        kind = "heal",
        icon = "Interface\\Icons\\INV_Potion_54",
        color = { 0.95, 0.25, 0.28, 1.0 },
    },
    magnet = {
        id = "magnet",
        name = "Ley-Vortex Focus",
        kind = "magnet",
        icon = "Interface\\Icons\\INV_Jewelry_Talisman_07",
        color = { 0.55, 0.85, 1.00, 1.0 },
    },
    gold = {
        id = "gold",
        name = "Legacy Gold Coin",
        kind = "gold",
        icon = "Interface\\Icons\\INV_Misc_Coin_01",
        color = { 1.00, 0.84, 0.18, 1.0 },
    },
    chest = {
        id = "chest",
        name = "Stronghold Supply Chest",
        kind = "chest",
        icon = "Interface\\Icons\\INV_Box_01",
        color = { 1.00, 0.72, 0.15, 1.0 },
    },
}
