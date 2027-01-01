-- Where the piece of Kaprova street stands in the world of the game and where its files are.
-- Within 10 km of the middle of the world the sun casts shadows as everywhere, and it is 5 km
-- from the nearest track and far from Brno.
local place = {origin = {x = -950000, y = -950000, z = 10000}, folder = nil}
-- Always read again: the files are big and needed only once.
function place.data(name) return dofile(place.folder .. name .. ".lua") end
return place
