-- The rules of Vlak without the engine.
local script_path = assert(arg[1])
package.path = script_path:match("^(.*[/\\])") .. "?.lua;" .. package.path
local vlak = require("ghost_vlak")

local function level(rows)
    local lines = {string.rep("#", 20)}
    for index = 1, 10 do lines[#lines + 1] = "#" .. (rows[index] or string.rep(".", 18)) .. "#" end
    lines[#lines + 1] = string.rep("#", 20)
    return table.concat(lines)
end
local function pad(text) return text .. string.rep(".", 18 - #text) end
local function play(map, moves) return vlak.follow(nil, map, moves) end

local map = level({pad("@ab"), pad("..."), pad("G")})
assert(vlak.valid(map) and not vlak.valid(map:gsub("@", ".")) and not vlak.valid(map:sub(2)) and not vlak.valid(map:gsub("a", "z")))

local game = play(map, "")
assert(game.state == "wait" and game.left == 2 and #game.train == 1)
game = play(map, "RR")
assert(game.state == "go" and game.left == 0 and #game.train == 3)
assert(game.train[1].x == 3 and game.train[2].x == 2 and game.train[3].x == 1)
assert(game.train[2].load == "a" and game.train[3].load == "b", "wagons keep the order of loading")

-- The gate opens only when everything is loaded.
assert(play(map, "DD").state == "crash")
game = play(map, "RRDDLL")
assert(game.state == "done" and game.train[1].x == game.gate.x and game.train[1].y == game.gate.y)
assert(game.train[2].way == "L" and game.train[3].way == "D")
assert(not vlak.step(game, "L") and game.moves == "RRDDLL", "a finished game stays")

-- Walls and the own train, its last wagon too.
assert(play(map, "U").state == "crash" and play(map, "L").state == "crash")
assert(play(map, "RL").state == "crash", "the engine cannot turn back into its wagon")
assert(play(level({pad("@abc"), pad("..."), pad("G")}), "RRRDLU").state == "crash")
assert(play(level({pad("@ab"), pad("..."), pad("G")}), "RRDLURDL").state == "go", "a train of three can circle")

-- Another player's game goes on from what is known and restarts when it differs.
game = play(map, "R")
assert(vlak.follow(game, map, "RR") == game and game.left == 0)
assert(vlak.follow(game, map, "D") ~= game)
assert(vlak.follow(nil, map, "RxR").moves == "R", "an unknown letter is not a move")

-- The author's own solutions finish every level of the original.
package.path = arg[0]:match("^(.*[/\\])") .. "?.lua;" .. package.path
local levels, solutions = require("ghost_vlak_levels"), require("vlak_solutions")
assert(#levels == 50 and #solutions == 50)
for number, solution in ipairs(solutions) do
    local played = play(levels[number], solution)
    assert(played.state == "done" and played.left == 0 and played.moves == solution, "level " .. number .. ": " .. played.state .. " after " .. #played.moves .. " of " .. #solution)
end

print("BisGhost vlak harness passed")
