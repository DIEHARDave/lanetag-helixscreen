-- LaneTag for HelixScreen: the screen side of the LaneTag family.
--
-- Two sources, one screen:
--   printer  LaneTag for Klipper runs on this printer. Status arrives by
--            subscription to its Klipper objects; actions are its NFC_*
--            G-code commands.
--   station  A LaneTag Station Wi-Fi on the network. Status is polled from
--            its /api/status; actions are its HTTP API.
-- "Auto" picks the printer when LaneTag for Klipper is there, else the
-- station when an address is set.

local palette = require("palette")

local LANE_TAGS = "lane_tags ff_nfc"
local NFC_OBJECTS = { "ff_nfc", "flsun_nfc" }

local MODE_NONE, MODE_PRINTER, MODE_STATION = 0, 1, 2

-- Subjects: the plugin's whole output; XML binds to them.
local s_mode = helix.subject.int("mode", MODE_NONE)
local s_source = helix.subject.string("source", "Looking for LaneTag...")
local s_reader = helix.subject.string("reader", "")
local s_reader_ok = helix.subject.int("reader_ok", 0) -- 0 unknown, 1 ok, 2 problem
local s_error = helix.subject.string("error", "")
local s_has_error = helix.subject.int("has_error", 0)
local s_has_last = helix.subject.int("has_last", 0)
local s_title = helix.subject.string("title", "No tag scanned yet")
local s_detail = helix.subject.string("detail", "Hold a tagged spool to the reader")
local s_status = helix.subject.string("status", "")
local s_uid = helix.subject.string("uid", "")
local s_color_idx = helix.subject.int("color_idx", 0)
local s_waiting = helix.subject.int("waiting", 0)
local s_can_spool = helix.subject.int("can_spool", 0)
local s_enabled = helix.subject.int("enabled", 1)
local s_enable_label = helix.subject.string("enable_label", "Pause")
local s_qr = helix.subject.int("qr", 0)
local s_qr_label = helix.subject.string("qr_label", "QR label")
local s_scale_on = helix.subject.int("scale_on", 0)
local s_scale = helix.subject.string("scale", "")
local s_can_tare = helix.subject.int("can_tare", 0)
local s_slots_note = helix.subject.string("slots_note", "")
local s_compact = helix.subject.int("compact", 0)
local s_tall = helix.subject.int("tall", 0)

local slots_table = nil -- created on first use (station mode)

-- Mode state ---------------------------------------------------------------

local mode = MODE_NONE
local generation = 0 -- bumps on every restart, so stale async work stops
local subscription = nil
local poll_timer = nil
local nfc_object = nil
local status = {} -- printer mode: {[object] = {field = value}}
local station = { status = nil, slots = {}, last_scan_id = nil }
local last_key = nil -- identity of the scan shown, to spot a new one
local overlay = nil
local inflight = 0
local open_page -- defined with the page, below

-- Helpers ------------------------------------------------------------------

local function trim(s)
    return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function set_error(msg)
    msg = msg or ""
    s_error:set(msg)
    s_has_error:set(msg ~= "" and 1 or 0)
end

local function parse_hex(hex)
    if type(hex) ~= "string" then return nil end
    hex = hex:gsub("^#", "")
    if not hex:match("^%x%x%x%x%x%x") then return nil end
    return tonumber(hex:sub(1, 2), 16), tonumber(hex:sub(3, 4), 16), tonumber(hex:sub(5, 6), 16)
end

-- Nearest palette entry by a weighted RGB distance ("redmean"), which
-- tracks how far apart two colors look better than plain RGB distance.
local function color_index(hex)
    local r, g, b = parse_hex(hex)
    if not r then return 0 end
    local best, best_d = 0, math.huge
    for i, p in ipairs(palette) do
        local rm = (r + p.r) / 2
        local dr, dg, db = r - p.r, g - p.g, b - p.b
        local d = (2 + rm / 256) * dr * dr + 4 * dg * dg + (2 + (255 - rm) / 256) * db * db
        if d < best_d then best, best_d = i, d end
    end
    return best
end

local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function base64(s)
    local out = {}
    for i = 1, #s, 3 do
        local a, b, c = s:byte(i, i + 2)
        local n = a * 65536 + (b or 0) * 256 + (c or 0)
        local chars = {}
        for k = 3, 0, -1 do
            local v = (n >> (6 * k)) & 63
            chars[#chars + 1] = B64:sub(v + 1, v + 1)
        end
        if not b then chars[3], chars[4] = "=", "=" elseif not c then chars[4] = "=" end
        out[#out + 1] = table.concat(chars)
    end
    return table.concat(out)
end

local function show_scan(scan)
    -- scan: {key, title, material, color, spool_id, uid, status, waiting,
    --        can_spool}; nil for "no scan yet"
    if not scan then
        s_has_last:set(0)
        s_title:set("No tag scanned yet")
        s_detail:set("Hold a tagged spool to the reader")
        s_status:set("")
        s_uid:set("")
        s_color_idx:set(0)
        s_waiting:set(0)
        s_can_spool:set(0)
        return
    end
    s_has_last:set(1)
    s_title:set(scan.title ~= "" and scan.title or "Unknown tag")
    local parts = {}
    if scan.material and scan.material ~= "" then parts[#parts + 1] = scan.material end
    local ci = color_index(scan.color)
    if ci > 0 then
        parts[#parts + 1] = palette[ci].name .. " #" .. scan.color:gsub("^#", ""):sub(1, 6):upper()
    end
    if scan.spool_id then parts[#parts + 1] = "Spoolman #" .. tostring(scan.spool_id) end
    s_detail:set(#parts > 0 and table.concat(parts, " - ") or "No filament data on the tag")
    s_status:set(scan.status or "")
    s_uid:set(scan.uid and scan.uid ~= "" and ("UID " .. scan.uid) or "")
    s_color_idx:set(ci)
    s_waiting:set(scan.waiting and 1 or 0)
    s_can_spool:set(scan.can_spool and 1 or 0)
end

local function announce(scan)
    -- A new scan since the plugin started: a toast, and in station mode the
    -- page when the station waits for a slot (lanetag-klipper shows its own
    -- prompt on the printer, so printer mode does not open the page).
    if not scan then return end
    if helix.settings.get("toast_on_scan") then
        helix.ui.toast("LaneTag: " .. (scan.title ~= "" and scan.title or "tag scanned"), "info")
    end
    if mode == MODE_STATION and scan.waiting and helix.settings.get("open_on_scan") then
        open_page()
    end
end

local function update_scan(scan, first)
    local key = scan and scan.key or nil
    show_scan(scan)
    if key ~= last_key then
        last_key = key
        if not first and key then announce(scan) end
    end
end

-- Printer mode (LaneTag for Klipper) -----------------------------------------

local function printer_refresh(first)
    local lt = status[LANE_TAGS] or {}
    local nfc = nfc_object and status[nfc_object] or {}
    local version = lt.version and (" " .. lt.version) or ""
    s_source:set("LaneTag for Klipper" .. version)

    local state = nfc.state or ""
    local reader = trim(nfc.reader)
    if state == "connected" then
        s_reader:set(reader ~= "" and reader or "Reader connected")
        s_reader_ok:set(1)
    elseif state == "" then
        s_reader:set("Waiting for LaneTag for Klipper")
        s_reader_ok:set(0)
    else
        s_reader:set("Reader " .. state .. (reader ~= "" and (": " .. reader) or ""))
        s_reader_ok:set(2)
    end
    set_error(state ~= "connected" and trim(nfc.error) or "")

    local enabled = nfc.enabled ~= false
    s_enabled:set(enabled and 1 or 0)
    s_enable_label:set(enabled and "Pause" or "Resume")
    s_qr:set(nfc.qr_scanning and 1 or 0)
    s_qr_label:set(nfc.qr_scanning and "Stop QR" or "QR label")

    local last = nfc.last
    local pending = nfc.pending == true
    if type(last) ~= "table" then
        update_scan(nil, first)
        return
    end
    local scan = {
        key = tostring(last.time or "") .. "/" .. tostring(last.uid or ""),
        title = trim(last.title),
        material = trim(last.material),
        color = last.color,
        spool_id = last.spool_id,
        uid = last.uid,
        waiting = pending,
        can_spool = (last.spool_id == nil) and trim(last.material) ~= "",
    }
    if pending then
        scan.status = "Waiting for a slot"
    elseif last.spool_id then
        scan.status = "Sent to the printer"
    else
        scan.status = "Not in Spoolman"
    end
    if not enabled then scan.status = "Paused: scans are ignored" end
    update_scan(scan, first)
end

local function merge(update, snapshot)
    if snapshot then
        status = {}
        for obj, fields in pairs(update) do status[obj] = fields end
        return
    end
    for obj, fields in pairs(update) do
        local cur = status[obj] or {}
        for k, v in pairs(fields) do cur[k] = v end
        status[obj] = cur
    end
end

local function start_printer(objects)
    mode = MODE_PRINTER
    s_mode:set(MODE_PRINTER)
    for _, name in ipairs(NFC_OBJECTS) do
        if objects[name] then nfc_object = name end
    end
    local want = { [LANE_TAGS] = true }
    if nfc_object then
        want[nfc_object] = { "enabled", "reader", "state", "error", "pending", "qr_scanning", "last" }
    end
    local first = true
    subscription = helix.moonraker.subscribe(want, function(update, snapshot)
        if first then
            local names = {}
            for name in pairs(update or {}) do names[#names + 1] = name end
            helix.log.debug("first status: " .. table.concat(names, ", "))
        end
        merge(update, snapshot)
        if snapshot and not status[LANE_TAGS] then
            s_reader:set("LaneTag for Klipper is not loaded (Klipper not ready?)")
            s_reader_ok:set(2)
        end
        printer_refresh(first)
        first = false
    end)
end

local function gcode(script)
    local ok, err = helix.gcode(script)
    if not ok then
        helix.ui.toast(tostring(err or "Command failed"), "error")
        return false
    end
    return true
end

-- Station mode (LaneTag Station Wi-Fi) ----------------------------------------

local function station_base()
    local host = trim(helix.settings.get("station_host"))
    if host == "" then return nil end
    if not host:match("^https?://") then host = "http://" .. host end
    return (host:gsub("/+$", ""))
end

local function station_printer()
    local n = helix.settings.get("station_printer") or 0
    if n <= 0 then return nil end
    return n - 1
end

local function http(method, path, body)
    local base = station_base()
    if not base then return nil, "no station address" end
    while inflight >= 2 do helix.sleep(100) end
    inflight = inflight + 1
    local headers = { ["Accept"] = "application/json" }
    local password = helix.settings.get("station_password") or ""
    if password ~= "" then headers["Authorization"] = "Basic " .. base64("admin:" .. password) end
    local opts = { headers = headers, timeout_ms = 8000 }
    if body then
        headers["Content-Type"] = "application/json"
        opts.body = helix.json.encode(body)
    end
    local res, err
    if method == "POST" then
        res, err = helix.http.post(base .. path, opts)
    else
        res, err = helix.http.get(base .. path, opts)
    end
    inflight = inflight - 1
    if not res then return nil, tostring(err) end
    if res.status == 401 then return nil, "the station wants a password (Settings)" end
    local data = helix.json.decode(res.body or "")
    if res.status ~= 200 then
        local msg = type(data) == "table" and (data.error or data.message) or nil
        return nil, msg or ("HTTP " .. tostring(res.status))
    end
    return data or {}
end

local function station_body(extra)
    local body = extra or {}
    local idx = station_printer()
    if idx then body.printer = idx end
    return body
end

local function station_refresh(st, first)
    local version = st.version and (" " .. st.version) or ""
    local where = trim(st.device)
    if st.ip and st.ip ~= "" then where = where .. (where ~= "" and " - " or "") .. st.ip end
    local printers = st.printers or {}
    local idx = station_printer() or st.active or 0
    local p = printers[idx + 1]
    local target = p and trim(p.name) or ""
    s_source:set("Station Wi-Fi" .. version .. (where ~= "" and (" (" .. where .. ")") or "")
        .. (target ~= "" and (" > " .. target) or ""))

    local reader = st.reader or {}
    if reader.ok then
        s_reader:set(trim(reader.name) ~= "" and trim(reader.name) or "Reader connected")
        s_reader_ok:set(1)
        set_error("")
    else
        s_reader:set("Reader not found")
        s_reader_ok:set(2)
        set_error(trim(reader.error))
    end

    local scale = st.scale
    if type(scale) == "table" and scale.enabled then
        s_scale_on:set(1)
        local text
        if scale.grams then
            text = string.format("%.0f g%s", scale.grams, scale.settled and "" or " ...")
        elseif scale.state == "connected" and not scale.calibrated then
            text = "Not calibrated"
        else
            text = "Scale " .. tostring(scale.state or "off")
        end
        if type(scale.sent) == "table" and scale.sent.message and scale.sent.message ~= "" then
            text = text .. " - " .. scale.sent.message
        end
        s_scale:set(text)
        s_can_tare:set(scale.can_tare and 1 or 0)
    else
        s_scale_on:set(0)
    end

    local scan = st.scan
    if type(scan) ~= "table" then
        update_scan(nil, first)
        return
    end
    local f = type(scan.filament) == "table" and scan.filament or {}
    local title = trim(scan.printer_title)
    if title == "" then title = trim(f.title) end
    if title == "" then title = trim(scan.describe) end
    update_scan({
        key = tostring(scan.id),
        title = title,
        material = trim(f.material),
        color = f.color,
        spool_id = scan.printer_spool or f.spool_id,
        uid = scan.uid,
        status = trim(scan.status),
        waiting = scan.waiting == true,
        can_spool = false,
    }, first)
end

local slot_rows = {}

local function load_slots()
    local gen = generation
    s_slots_note:set("Reading the printer's slots...")
    local q = ""
    local idx = station_printer()
    if idx then q = "?printer=" .. idx end
    local data, err = http("GET", "/api/slots" .. q)
    if gen ~= generation or not slots_table then return end
    if not data then
        s_slots_note:set("Slots: " .. err)
        return
    end
    if data.ok == false then
        s_slots_note:set("Slots: " .. trim(data.error))
        return
    end
    slot_rows = {}
    local rows = {}
    for _, sl in ipairs(data.slots or {}) do
        local key = tostring(sl.slot)
        slot_rows[key] = sl
        local ci = color_index(sl.color)
        rows[#rows + 1] = {
            key = key,
            trim(sl.label) ~= "" and trim(sl.label) or ("Slot " .. key),
            trim(sl.material),
            ci > 0 and palette[ci].name or "",
            sl.loaded and "Loaded" or "Empty",
        }
    end
    slots_table:set_rows(rows)
    s_slots_note:set(#rows > 0 and "Tap a slot to send the last tag to it" or "The printer reports no slots")
end

local function assign_station_slot(slot)
    local data, err = http("POST", "/api/assign", station_body({ slot = slot }))
    if not data then
        helix.ui.toast("Assign failed: " .. err, "error")
        return
    end
    helix.ui.toast(data.message and data.message ~= "" and data.message or ("Sent to slot " .. slot),
        data.ok == false and "error" or "success")
end

local function poll()
    local gen = generation
    local first = station.status == nil
    local st, err = http("GET", "/api/status")
    if gen ~= generation then return end
    if not st then
        s_reader:set("Station not reachable: " .. err)
        s_reader_ok:set(2)
        return
    end
    station.status = st
    station_refresh(st, first)
end

local function start_station()
    mode = MODE_STATION
    s_mode:set(MODE_STATION)
    s_source:set("Station Wi-Fi " .. (station_base() or ""))
    s_reader:set("Connecting...")
    s_reader_ok:set(0)
    local seconds = helix.settings.get("poll_seconds") or 2
    poll()
    poll_timer = helix.timer.every(seconds * 1000, poll)
end

-- Start / restart ------------------------------------------------------------

local function stop()
    generation = generation + 1
    if subscription then subscription:cancel() end
    if poll_timer then poll_timer:cancel() end
    subscription, poll_timer, nfc_object = nil, nil, nil
    status, station = {}, { status = nil, slots = {} }
    last_key = nil
    set_error("")
    s_scale_on:set(0)
    show_scan(nil)
end

local function start()
    stop()
    local gen = generation
    local source = helix.settings.get("source") or "Auto"
    local objects = {}
    if source ~= "Station Wi-Fi" then
        -- Klipper leaves out objects it does not have, so the answer names
        -- the ones that are there.
        local want = { [LANE_TAGS] = { "version" } }
        for _, name in ipairs(NFC_OBJECTS) do want[name] = { "state" } end
        local res, err = helix.moonraker.query(want)
        if gen ~= generation then return end
        -- The answer is the whole JSON-RPC message ({"result": {"status":
        -- {...}}}) on HelixScreen 1.2; take the status map from any layer.
        -- An object Klipper does not have comes back empty.
        local found = res
        if type(found) == "table" and type(found.result) == "table" then found = found.result end
        if type(found) == "table" and type(found.status) == "table" then found = found.status end
        if type(found) == "table" then
            for name, fields in pairs(found) do
                if type(fields) == "table" and next(fields) ~= nil then objects[name] = true end
            end
        end
        helix.log.debug("LaneTag for Klipper objects: " .. (helix.json.encode(res or {}):sub(1, 200))
            .. (err and (" error " .. tostring(err)) or ""))
    end
    if source ~= "Station Wi-Fi" and objects[LANE_TAGS] then
        start_printer(objects)
    elseif source ~= "LaneTag for Klipper" and station_base() then
        start_station()
    else
        mode = MODE_NONE
        s_mode:set(MODE_NONE)
        if source == "LaneTag for Klipper" then
            s_source:set("LaneTag for Klipper not found on this printer")
        elseif source == "Station Wi-Fi" then
            s_source:set("Set the station address in the plugin settings")
        else
            s_source:set("LaneTag not found")
        end
        s_reader:set("Install LaneTag for Klipper, or set a Station Wi-Fi address in Settings > Plugins > LaneTag")
        s_reader_ok:set(2)
    end
end

-- The page -------------------------------------------------------------------

open_page = function()
    if overlay and overlay.is_open() then return end
    overlay = helix.ui.overlay("lanetag__page", {
        on_open = function()
            if mode == MODE_STATION then load_slots() end
        end,
        on_close = function() overlay = nil end,
    })
end

local function ensure_table()
    slots_table = helix.ui.table("slots", {
        columns = { { title = "Slot", width = 34 }, { title = "Material", width = 22 },
                    { title = "Color", width = 24 }, { title = "State" } },
        on_activate = function(key)
            local sl = slot_rows[key]
            if not sl then return end
            local slot = tonumber(key)
            local label = trim(sl.label) ~= "" and trim(sl.label) or ("slot " .. key)
            helix.ui.confirm("Send to " .. label,
                "Assign " .. s_title:get() .. " to " .. label .. "?", {
                    confirm_text = "Assign",
                    on_confirm = function() assign_station_slot(slot) end,
                })
        end,
    })
end
ensure_table()

helix.ui.on("open", function() open_page() end)

helix.ui.on("rescan", function()
    if mode == MODE_PRINTER then
        if gcode("NFC_RESCAN") then helix.ui.toast("Reading the tag again", "info") end
    elseif mode == MODE_STATION then
        local ok, err = http("POST", "/api/rescan", {})
        helix.ui.toast(ok and "Reading the tag again" or ("Rescan failed: " .. err), ok and "info" or "error")
    end
end)

helix.ui.on("cancel", function()
    if mode == MODE_PRINTER then
        gcode("NFC_CANCEL")
    elseif mode == MODE_STATION then
        local ok, err = http("POST", "/api/cancel", station_body({}))
        if not ok then helix.ui.toast("Cancel failed: " .. err, "error") end
        poll()
    end
end)

-- Printer mode: lanetag-klipper's own slot prompt, which HelixScreen shows
-- as an action prompt. It lists that printer's real slots or lanes.
helix.ui.on("pick_slot", function()
    if mode == MODE_PRINTER then
        gcode("NFC_PROMPT")
    elseif mode == MODE_STATION then
        load_slots()
    end
end)

helix.ui.on("resend", function()
    if mode ~= MODE_STATION then return end
    local data, err = http("POST", "/api/resend", station_body({}))
    if not data then
        helix.ui.toast("Resend failed: " .. err, "error")
    else
        helix.ui.toast(trim(data.message) ~= "" and data.message or "Sent again", data.ok == false and "error" or "success")
    end
end)

helix.ui.on("create_spool", function()
    if mode ~= MODE_PRINTER then return end
    if gcode("NFC_CREATE_SPOOL") then helix.ui.toast("Adding the spool to Spoolman", "info") end
end)

helix.ui.on("qr", function()
    if mode ~= MODE_PRINTER then return end
    if s_qr:get() == 1 then
        gcode("NFC_QR_CANCEL")
    elseif gcode("NFC_QR_SCAN") then
        helix.ui.toast("Hold the spool label up to the camera", "info")
    end
end)

helix.ui.on("toggle_enabled", function()
    if mode ~= MODE_PRINTER then return end
    gcode(s_enabled:get() == 1 and "NFC_DISABLE" or "NFC_ENABLE")
end)

helix.ui.on("tare", function()
    if mode ~= MODE_STATION then return end
    local data, err = http("POST", "/api/scale", { tare = true })
    helix.ui.toast(data and "Scale zeroed" or ("Tare failed: " .. err), data and "success" or "error")
end)

helix.ui.on("weigh", function()
    if mode ~= MODE_STATION then return end
    local data, err = http("POST", "/api/scale", {})
    if not data then
        helix.ui.toast("Send failed: " .. err, "error")
    else
        helix.ui.toast(trim(data.message) ~= "" and data.message or "Weight sent", data.ok == false and "error" or "success")
    end
    poll()
end)

-- Filament slot menu: "Send last tag here" --------------------------------------

local function slot_number(ctx)
    -- The printer's 1-based slot. HelixScreen labels a slot with a noun and
    -- its number across all units ("Lane 5", "Slot 2"), while ctx.slot
    -- counts from the start of its own unit, so the label wins.
    local n = tonumber(trim(ctx.label):match("(%d+)$"))
    if n and n > 0 then return n end
    if (ctx.unit or 0) == 0 and ctx.slot then return ctx.slot + 1 end
    return nil
end

local function slot_target(ctx)
    -- printer mode: which NFC_ASSIGN argument names this slot
    local label = trim(ctx.label)
    if label:match("^lane%d+$") then return "LANE=" .. label end
    local n = slot_number(ctx)
    return n and ("SLOT=" .. n) or nil
end

helix.ui.on("can_assign_here", function(ctx)
    if mode == MODE_NONE or s_has_last:get() ~= 1 then return false end
    local ok = (mode == MODE_PRINTER) and slot_target(ctx) or slot_number(ctx)
    if not ok then
        return { visible = true, enabled = false, reason = "Use the LaneTag page" }
    end
    return true
end)

helix.ui.on("assign_here", function(ctx)
    if mode == MODE_PRINTER then
        local target = slot_target(ctx)
        if not target then return end
        -- NFC_ASSIGN needs a scan waiting for a slot; NFC_PROMPT makes the
        -- last tag wait again, and the assign closes its prompt.
        local script = "NFC_ASSIGN " .. target
        if s_waiting:get() ~= 1 then script = "NFC_PROMPT\n" .. script end
        if gcode(script) then
            helix.ui.toast("Sent " .. s_title:get() .. " to " .. trim(ctx.label), "success")
        end
    elseif mode == MODE_STATION then
        local n = slot_number(ctx)
        if n then assign_station_slot(n) end
    end
end)

-- The home tile ------------------------------------------------------------------

helix.widget("tile", {
    on_size = function(cols, rows, w, h)
        s_compact:set((cols < 2 and rows < 2) and 1 or 0)
        s_tall:set(rows >= 2 and 1 or 0)
    end,
})

-- Settings ---------------------------------------------------------------------------

for _, key in ipairs({ "source", "station_host", "station_password", "station_printer", "poll_seconds" }) do
    helix.settings.on_change(key, function() start() end)
end

-- A printer switch reloads every plugin; a Moonraker reconnect keeps it, so
-- look again when the connection comes back.
helix.printer.watch("connected", function(c)
    if c then start() end
end)

function on_unload()
    stop()
end

start()
