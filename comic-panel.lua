-- Comic book panel. Draws a "POW!" on a spiky explosion, with speed lines and
-- Ben-Day dots, on a Pimoroni Inky Impression 7.3" Spectra 6 e-paper display.
-- The explosion's spikes change with every run.
--
-- Wiring, by the display's 40 pin header: CS (pin 24) to A1, SCLK (pin 23) to
-- A0, DC (pin 15) to B0, MOSI (pin 19) to B1, 3V3 (pin 1) to a port's VOUT and
-- GND (pin 6) to GND. RESET (pin 13) is tied to the display's 3V3 and BUSY
-- (pin 11) is not connected.
--
-- The command sequence follows Pimoroni's inky library (inky_e673.py)

local DC_PIN = "B0"

local SPI = {
    sclk_pin = "A0",
    mosi_pin = "B1",
    miso_pin = "F0", -- not wired. The display is write only
    cs_pin = "A1",
    frequency = 8000,
}

local SPI_HOLD_CS = { hold_cs = true }

for key, value in pairs(SPI) do
    SPI_HOLD_CS[key] = value
end

-- Controller color codes. Code 4 is not a color
local BLACK, WHITE, YELLOW, RED, BLUE = 0, 1, 2, 3, 5

local CENTER_X, CENTER_Y = 400, 240
local SPIKES = 16
local SPIKE_ANGLE = 2 * math.pi / SPIKES

local TEXT_UNIT = 22 -- pixels per glyph unit. Glyphs are 4 units tall
local TEXT_WIDTH = 12.6
local TEXT_TILT = -0.14 -- radians, rising to the right
local STROKE = 0.45 -- glyph units either side of a stroke's center line
local OUTLINE = 0.2
local SHADOW = 0.3

local function command(code, parameters)
    device.digital.set_output(DC_PIN, false)

    if parameters == nil then
        device.spi.write(string.char(code), SPI)
        return
    end

    device.spi.write(string.char(code), SPI_HOLD_CS)
    device.digital.set_output(DC_PIN, true)
    device.spi.write(parameters, SPI)
end

-- The radius of a star with valleys between spike tips, at an angle. Tips sit
-- at whole multiples of SPIKE_ANGLE plus the offset, valleys halfway between
local function star_radius(angle, valley, tips, offset)
    local position = (angle - offset) / SPIKE_ANGLE % SPIKES
    local spike = math.floor(position)
    local fraction = position - spike
    local tip = tips[spike + 1]

    if fraction < 0.5 then
        return tip + (valley - tip) * fraction * 2
    end

    return valley + (tips[(spike + 1) % SPIKES + 1] - valley) * (fraction - 0.5) * 2
end

-- Distance in glyph units from a point to the nearest stroke of "POW!"
local glyphs = {}

local function stroke_distance(u, v)
    local nearest = math.huge

    for _, glyph in ipairs(glyphs) do
        if u > glyph.left - 1 and u < glyph.right + 1 then
            for _, segment in ipairs(glyph.segments) do
                local ax, ay, bx, by = segment[1], segment[2], segment[3], segment[4]
                local dx, dy = bx - ax, by - ay
                local length_squared = dx * dx + dy * dy
                local t = 0

                if length_squared > 0 then
                    t = math.max(0, math.min(1, ((u - ax) * dx + (v - ay) * dy) / length_squared))
                end

                local px, py = ax + t * dx - u, ay + t * dy - v

                nearest = math.min(nearest, math.sqrt(px * px + py * py))
            end
        end
    end

    return nearest
end

-- Each glyph is a list of polylines in units, 4 tall, placed at its offset
local glyph_shapes = {
    { offset = 0, lines = {
        { 0, 4, 0, 0, 1.9, 0, 2.6, 0.5, 2.6, 1.6, 1.9, 2.1, 0, 2.1 }, -- P
    } },
    { offset = 3.8, lines = {
        { 0.6, 0, 2.0, 0, 2.6, 0.7, 2.6, 3.3, 2.0, 4, 0.6, 4, 0, 3.3, 0, 0.7, 0.6, 0 }, -- O
    } },
    { offset = 7.6, lines = {
        { 0, 0, 0.75, 4, 1.6, 1.4, 2.45, 4, 3.2, 0 }, -- W
    } },
    { offset = 12.3, lines = {
        { 0, 0, 0, 2.7 }, -- !
        { 0, 4, 0, 4 },
    } },
}

for _, shape in ipairs(glyph_shapes) do
    local glyph = { left = math.huge, right = -math.huge, segments = {} }

    for _, line in ipairs(shape.lines) do
        for index = 1, #line - 2, 2 do
            local ax, bx = line[index] + shape.offset, line[index + 2] + shape.offset

            table.insert(glyph.segments, { ax, line[index + 1], bx, line[index + 3] })
            glyph.left = math.min(glyph.left, ax, bx)
            glyph.right = math.max(glyph.right, ax, bx)
        end
    end

    table.insert(glyphs, glyph)
end

-- Outer red burst and inner yellow burst, with spike lengths jittered so every
-- run explodes differently
local outer_tips = {}
local inner_tips = {}

for spike = 1, SPIKES do
    outer_tips[spike] = math.random(270, 330)
    inner_tips[spike] = math.random(215, 250)
end

-- Speed lines start at a random distance beyond the burst
local speed_line_starts = {}

for line = 1, 40 do
    speed_line_starts[line] = math.random(15, 90)
end

-- Switching the port power off and on resets the display, because RESET is
-- tied to its 3V3. This switches every port off, not only the display's. The
-- waits below are the longest times inky_e673.py allows each step, which it
-- also uses when it cannot read BUSY
device.power.set_vout(0)
device.sleep(1)
device.power.set_vout(3.3)
device.sleep(0.3)

command(0xAA, "\x49\x55\x20\x08\x09\x18")
command(0x01, "\x3F") -- PWR
command(0x00, "\x5F\x69") -- PSR
command(0x05, "\x40\x1F\x1F\x2C") -- BTST1
command(0x08, "\x6F\x1F\x1F\x22") -- BTST3
command(0x06, "\x6F\x1F\x17\x17") -- BTST2
command(0x03, "\x00\x54\x00\x44") -- POFS
command(0x60, "\x02\x00") -- TCON
command(0x30, "\x08") -- PLL: dynamic frame rate
command(0x50, "\x3F") -- CDI: white border
command(0x61, "\x03\x20\x01\xE0") -- TRES: 800x480
command(0xE3, "\x2F") -- PWS
command(0x82, "\x01") -- VDCS

-- CS is released between transfers while the next rows are worked out, so
-- noise on SCLK during the pause can't clock stray bits into the picture. The
-- display keeps taking data across CS frames while DC stays high
device.digital.set_output(DC_PIN, false)
device.spi.write("\x10", SPI) -- DTM1
device.digital.set_output(DC_PIN, true)

local color_bytes = {}

for _, color in ipairs({ BLACK, WHITE, YELLOW, RED, BLUE }) do
    color_bytes[color] = string.char(color << 4 | color)
end

-- The picture is worked out in 2x2 pixel blocks, 400 across and 240 down, so
-- each block is one byte, repeated on both of its rows. Ten block rows make
-- 8000 bytes per transfer, under the 8191 byte SPI limit
local chunk = {}
local cos_tilt, sin_tilt = math.cos(TEXT_TILT), math.sin(TEXT_TILT)

for block_row = 0, 239 do
    local y = block_row * 2 + 1
    local dy = (y - CENTER_Y) * 1.35 -- the burst is 1.35 times wider than tall
    local row = {}

    for block_column = 0, 399 do
        local x = block_column * 2 + 1
        local dx = x - CENTER_X
        local radius = math.sqrt(dx * dx + dy * dy)
        local angle = math.atan(dy, dx)
        local color = nil

        -- Panel border
        if x < 10 or x > 790 or y < 10 or y > 470 then
            color = BLACK
        end

        -- "POW!", tilted about the center, with a black outline and a black
        -- drop shadow down and to the right
        if color == nil then
            local tilted_x = (x - CENTER_X) * cos_tilt - (y - CENTER_Y) * sin_tilt
            local tilted_y = (x - CENTER_X) * sin_tilt + (y - CENTER_Y) * cos_tilt
            local u = tilted_x / TEXT_UNIT + TEXT_WIDTH / 2
            local v = tilted_y / TEXT_UNIT + 2

            if u > -1 and u < TEXT_WIDTH + 1 and v > -1 and v < 5.5 then
                local distance = stroke_distance(u, v)

                if distance < STROKE then
                    color = RED
                elseif distance < STROKE + OUTLINE then
                    color = BLACK
                elseif stroke_distance(u - SHADOW, v - SHADOW) < STROKE + OUTLINE then
                    color = BLACK
                end
            end
        end

        -- Inner yellow burst inside an outer red burst, each outlined
        if color == nil then
            local inner = star_radius(angle, 175, inner_tips, SPIKE_ANGLE / 2)
            local outer = star_radius(angle, 215, outer_tips, 0)

            if radius < inner then
                color = YELLOW
            elseif radius < inner + 5 then
                color = BLACK
            elseif radius < outer then
                color = RED
            elseif radius < outer + 7 then
                color = BLACK
            else
                -- Speed lines: thin wedges that widen outwards
                local line_position = (angle + math.pi) / (2 * math.pi) * 40
                local line = math.floor(line_position)

                if line_position - line < 0.12 and radius > outer + speed_line_starts[line % 40 + 1] then
                    color = BLACK
                end
            end
        end

        -- Ben-Day dots on a 14 pixel grid, growing towards the corners
        if color == nil then
            local cell_x = x % 14 - 7
            local cell_y = y % 14 - 7
            local dot_radius = 1.5 + 4.5 * math.min(radius / 500, 1)

            if cell_x * cell_x + cell_y * cell_y < dot_radius * dot_radius then
                color = BLUE
            else
                color = WHITE
            end
        end

        row[block_column + 1] = color_bytes[color]
    end

    local line = table.concat(row)

    chunk[#chunk + 1] = line
    chunk[#chunk + 1] = line

    if #chunk == 20 then
        device.spi.write(table.concat(chunk), SPI)
        chunk = {}
    end
end

command(0x04) -- PON
device.sleep(0.3)

command(0x06, "\x6F\x1F\x17\x49") -- BTST2: second setting before refresh
command(0x12, "\x00") -- DRF: full refresh
device.sleep(40)

command(0x02, "\x00") -- POF
device.sleep(0.3)
command(0x00, "\x4F\x6E") -- PSR
device.sleep(0.3)

print("Refresh done")
