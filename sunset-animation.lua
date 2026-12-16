-- Animates a sun setting and rising over a shimmering sea, with a darkening
-- sky, twinkling stars and shooting stars, on an Adafruit 1.9" 320x170 ST7789
-- display.
--
-- Wiring: SCK to A0, MOSI to A1, TCS to B0, DC to B1, VIN to a port's VOUT and
-- GND to GND. RST and Lite are not connected, because the display resets
-- itself at power on and its backlight defaults to on.

local DC_PIN = "B1"

local SPI = {
    sclk_pin = "A0",
    mosi_pin = "A1",
    miso_pin = "F0", -- not wired. The display is write only
    cs_pin = "B0",
    mode = 0,
    frequency = 8000,
}

local SPI_HOLD_CS = { hold_cs = true }

for key, value in pairs(SPI) do
    SPI_HOLD_CS[key] = value
end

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

local function rgb565(red, green, blue)
    local color = (red >> 3) << 11 | (green >> 2) << 5 | blue >> 3

    return string.char(color >> 8, color & 0xFF)
end

local function draw(x, y, width, height, row)
    -- The 170 visible rows sit 35 rows into the controller's 240 row memory
    local top = y + 35
    local bottom = top + height - 1

    command(0x2A, string.char(x >> 8, x & 0xFF, (x + width - 1) >> 8, (x + width - 1) & 0xFF)) -- CASET
    command(0x2B, string.char(top >> 8, top & 0xFF, bottom >> 8, bottom & 0xFF)) -- RASET

    device.digital.set_output(DC_PIN, false)
    device.spi.write("\x2C", SPI_HOLD_CS) -- RAMWR
    device.digital.set_output(DC_PIN, true)

    -- One row per transfer keeps memory use to a single row of pixels
    for line = y, y + height - 2 do
        device.spi.write(row(line), SPI_HOLD_CS)
    end

    device.spi.write(row(y + height - 1), SPI)
end

device.power.set_vout(3.3)
device.sleep(0.1)

command(0x01) -- SWRESET
device.sleep_ms(150)
command(0x11) -- SLPOUT
device.sleep_ms(120)
command(0x3A, "\x55") -- COLMOD: 16 bits per pixel
command(0x36, "\x60") -- MADCTL: landscape, 320 columns by 170 rows
command(0x21) -- INVON: the IPS panel needs inverted colors
command(0x13) -- NORON
command(0x29) -- DISPON

local sun = rgb565(255, 220, 90)
local sea = rgb565(20, 30, 80)
local glint = rgb565(255, 170, 60)

local sea_row = string.rep(sea, 320)

draw(0, 105, 320, 65, function()
    return sea_row
end)

print("Sunset animation started")

-- The sky darkens in 16 levels as the sun sets, from the sunset colors at
-- level 0 to night at level 15, in bands of 3 rows down to the horizon on row
-- 105
local function sky_color(y, level)
    local band = y // 3
    local red = 40 + band * 6
    local green = 20 + band * 3
    local blue = 90 - band * 2

    return rgb565(red + (5 + band - red) * level // 15,
        green + (5 + band // 2 - green) * level // 15,
        blue + (30 + band // 2 - blue) * level // 15)
end

local sun_y = 60
local step = 1
local sky_level = 0
local repaint_order = {} -- sky rows in random order, repainted from next_repaint onwards
local next_repaint = 106 -- past the last row, so nothing to repaint
local shown = {} -- the sky color on screen for each row

local shown_star = {} -- the star color on screen for each starry row, nil while hidden

for y = 0, 104 do
    shown[y] = sky_color(y, sky_level)
end

-- At most one star per row, in rows 0 to 90
local stars = {}
local star_rows = {}

for _ = 1, 35 do
    stars[math.random(0, 90)] = math.random(0, 319)
end

for y in pairs(stars) do
    star_rows[#star_rows + 1] = y
end

-- Stars brighten towards white as the sky darkens, and twinkle between 40 and
-- 100 percent of that brightness
local function star_color(level)
    local brightness = (80 + (level - 8) * 25) * math.random(40, 100) // 100

    return rgb565(brightness, brightness, brightness)
end

local meteor = nil -- the shooting star in flight
local meteor_colors = { rgb565(255, 255, 255), rgb565(150, 150, 170), rgb565(70, 70, 90) } -- head, then tail
local lit = {} -- shooting star pixels on screen, as lit[y][x] = color

local function pixel_color(x, y)
    if lit[y] ~= nil and lit[y][x] ~= nil then
        return lit[y][x]
    end

    if stars[y] == x and shown_star[y] ~= nil then
        return shown_star[y]
    end

    return shown[y]
end

local function sky_row(line, left, width)
    local row = string.rep(shown[line], width)
    local distance = sun_y - line

    if distance <= 45 and distance >= -45 then
        local half_width = math.floor(math.sqrt(45 * 45 - distance * distance))

        row = string.rep(shown[line], 160 - half_width - left)
            .. string.rep(sun, half_width * 2 + 1)
            .. string.rep(shown[line], left + width - 161 - half_width)
    end

    local star_x = stars[line]

    if shown_star[line] ~= nil and star_x >= left and star_x < left + width then
        local offset = (star_x - left) * 2

        row = string.sub(row, 1, offset) .. shown_star[line] .. string.sub(row, offset + 3)
    end

    for x, color in pairs(lit[line] or {}) do
        if x >= left and x < left + width then
            local offset = (x - left) * 2

            row = string.sub(row, 1, offset) .. color .. string.sub(row, offset + 3)
        end
    end

    return row
end

draw(0, 0, 320, 105, function(line)
    return sky_row(line, 0, 320)
end)

-- Each frame redraws the 91 pixel wide column around the sun, centred on
-- x=160: the sky and sun above the horizon, then the reflection below it.
-- When the sky changes level, 18 random rows per frame take the new color
-- across the full width, so no single frame redraws the whole sky
while true do
    local level = math.min((sun_y - 60) * 15 // 90, 15)

    if level ~= sky_level then
        sky_level = level
        next_repaint = 1

        for index = 1, 105 do
            repaint_order[index] = index - 1
        end

        for index = 105, 2, -1 do
            local other = math.random(index)

            repaint_order[index], repaint_order[other] = repaint_order[other], repaint_order[index]
        end
    end

    for index = next_repaint, math.min(next_repaint + 17, 105) do
        local y = repaint_order[index]

        shown[y] = sky_color(y, sky_level)
        shown_star[y] = nil

        -- Stars come out from level 8, rows 0 to 49 first, then 6 rows nearer
        -- the horizon with each level. The sun's top edge stays below a
        -- star's row while it shows, including the frames the rising sun
        -- takes to repaint the star away
        if stars[y] ~= nil and sky_level >= math.max(8, (y - 8) // 6 + 2) then
            shown_star[y] = star_color(sky_level)
        end

        draw(0, y, 320, 1, function(line)
            return sky_row(line, 0, 320)
        end)
    end

    next_repaint = next_repaint + 18

    for _ = 1, 5 do
        local y = star_rows[math.random(#star_rows)]

        if shown_star[y] ~= nil then
            shown_star[y] = star_color(sky_level)

            draw(stars[y], y, 1, 1, function()
                return pixel_color(stars[y], y)
            end)
        end
    end

    -- A shooting star starts on about 1 in 100 dark frames, in rows 2 to 25
    -- so it never reaches the sun
    if meteor == nil and sky_level >= 10 and math.random(100) == 1 then
        local direction = math.random(0, 1) * 2 - 1
        local start_x = math.random(0, 240)

        if direction < 0 then
            start_x = math.random(79, 319)
        end

        meteor = { x = start_x, y = math.random(2, 25), direction = direction, frame = 0 }
    end

    -- It crosses 8 segments of 9 pixels, one per frame, dropping a row every 3
    -- pixels. Behind the head, the tail dims over 2 segments, and the segment
    -- after that is erased
    if meteor ~= nil then
        for age = 0, 3 do
            local segment = meteor.frame - age

            if segment >= 0 and segment < 8 then
                for run = 0, 2 do
                    local y = meteor.y + segment * 3 + run
                    local left = meteor.x + meteor.direction * (segment * 9 + run * 3)

                    if meteor.direction < 0 then
                        left = left - 2
                    end

                    lit[y] = lit[y] or {}

                    for x = left, left + 2 do
                        lit[y][x] = meteor_colors[age + 1]
                    end

                    draw(left, y, 3, 1, function()
                        return pixel_color(left, y) .. pixel_color(left + 1, y) .. pixel_color(left + 2, y)
                    end)
                end
            end
        end

        meteor.frame = meteor.frame + 1

        if meteor.frame > 10 then
            meteor = nil
        end
    end

    local top = math.min(math.max(sun_y - 46, 0), 104) -- one row above the sun clears its previous top edge

    draw(115, top, 91, 105 - top, function(line)
        return sky_row(line, 115, 91)
    end)

    -- Reflection stripes every 6 rows shrink with distance from the horizon
    -- and with how much of the sun is still above it
    local visible = math.min(math.max(150 - sun_y, 0), 45)

    draw(115, 106, 91, 64, function(line)
        if visible == 0 or line < 108 or line > 165 or (line - 108) % 6 >= 2 then
            return string.rep(sea, 91)
        end

        local half_width = (45 - (line - 105) * 3 // 5) * visible // 45 + math.random(-3, 3)
        half_width = math.max(math.min(half_width, 45), 0)

        return string.rep(sea, 45 - half_width)
            .. string.rep(glint, half_width * 2 + 1)
            .. string.rep(sea, 45 - half_width)
    end)

    -- The sun sinks 45 rows past the horizon, so the night lasts as long as
    -- the sunset, then rises back
    sun_y = sun_y + step

    if sun_y >= 195 or sun_y <= 60 then
        step = -step
    end

    device.sleep_ms(20)
end
