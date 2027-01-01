-- What stands on the monitors in the dispatcher's hall, and only that. They are Czech for everybody, as the
-- signs in the stations are; the font of the monitors has no other letters than the Czech ones.
return {
    line = "TRAŤ A", graph = "GRAFIKON", graph_title = "GRAFIKON  TRAŤ A   plán a skutečnost", trains = "VLAKY NA TRATI",
    to_skalka = "směr Skalka", to_dejvicka = "směr Dejvická", depot = "DEPO", platform = "NÁSTUPIŠTĚ",
    auto = "AUT", hand = "RUČ", automatic = "AUTOMATICKY", by_hand = "RUČNĚ", no_switches = "BEZ VÝHYBEK",
    calls = "VOLAJÍ DISPEČINK", no_calls = "Nikdo nevolá.", alarms = "VÝSTRAHY", no_alarms = "Žádná výstraha.",
    take_over = "PŘEVZÍT DO RUČNÍ OBSLUHY", give_back = "VRÁTIT AUTOMATU", cancel_route = "ZRUŠIT CESTU", hold = "DRŽET VLAK", release = "PUSTIT VLAK", choose = "Vyber stanici nebo vlak.",
    empty_seat = "Pult řídí automat. Sedni si k němu.",
    other_seat = "Pult řídí %s.",
    chosen = "Vlak %02d, %s, %s", headway = "rozestup", confirm = "POTVRDIT ZRUŠENÍ",
    busy = "Tmavě červenou cestu nejde postavit, kolej je obsazená.",
    speak = "MLUVIT S VLAKEM", train = "Vlak %02d", to_driver = "Mluvíš s: %s", leave_it = "ZPĚT",
    -- what he says into the radio, under "game.hall.say." in the locales; none of it allows to pass a signal at Stop
    replies = {{"VYČKAT", "wait"}, {"PODLE NÁVĚSTÍ", "signals"}, {"ZŮSTAT VE STANICI", "station"}, {"UPŘESNIT HLÁŠENÍ", "detail"}, {"ROZUMÍM, KONEC", "understood"}},
    close = "ZAVŘÍT  (E)", no_signal = "BEZ SIGNÁLU",
    monitors = {trains = "VLAKY", main = "TRAŤ", station = "STANICE", dejvicka = "DEJVICKÁ", graph = "GRAFIKON"},
    plan = "bílá: plán", down = "červená: jede na Skalku", up = "modrá: jede na Dejvickou", players = "tučně: hráč",
    number = "vlak", driver = "řídí", place = "místo", delay = "zpoždění", computer = "automat", you = "ty", player = "hráč",
    stands = "stojí", between = "%s až %s", on_time = "včas", late = "+%d min", unknown = "bez řádu", ["in"] = "ve stanici %s", in_depot = "depo",
    asked = "ČEKÁ NA DISPEČERA HRY", open = "CESTA POSTAVENA", used = "VLAK JEDE PO CESTĚ",
    manual_alarm = "Stanice převzata do ruční obsluhy", automatic_alarm = "Stanice vrácena automatu", waits_alarm = "Vlak %s stojí před návěstí Stůj",
    stays_alarm = "Vlak %s stojí ve stanici déle než obvykle", late_alarm = "Vlak %s má zpoždění %d min", refused_alarm = "Cesta nešla postavit",
    escaped_alarm = "Vlak %s odjel dřív, než šel zadržet",
    -- the routes by the names of the game
    routes = {
        ["81"] = {["2in2"] = "2. kolej průjezd", ["1out1"] = "1. kolej průjezd", ["2in1"] = "z 2. na 1. kolej", ["1out2"] = "z 1. na 2. kolej"},
        ["82"] = {["2in2"] = "2. kolej průjezd", ["2in3"] = "z 2. na obratovou", ["1in3"] = "z 1. na obratovou", ["3out1"] = "z obratové na 1.", ["3out2"] = "z obratové na 2."},
        ["83"] = {["2in2"] = "2. kolej průjezd", ["1out1"] = "1. kolej průjezd", ["2in3"] = "z 2. na 3. kolej", ["1in0"] = "z 1. na 0. kolej", ["3out2"] = "ze 3. na 2. kolej",
            ["0out1"] = "z 0. na 1. kolej", ["2in1"] = "z 2. na 1. za spojkou", ["2out1"] = "z 2. na 1. ve stanici"},
        ["84"] = {["2in2"] = "2. kolej do depa", ["2in1"] = "z 2. na 1. kolej", ["1in1"] = "z depa k nástupišti"},
    },
}
