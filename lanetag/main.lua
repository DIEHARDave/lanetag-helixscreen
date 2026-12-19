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

-- LaneTag for Klipper's objects: lanetag_klipper from v0.12; up to v0.11
-- ff_nfc ([flsun_nfc] on the FLSUN T1) and "lane_tags ff_nfc". start()
-- picks the ones the printer has.
local LANE_TAGS_NAMES = { "lane_tags lanetag_klipper", "lane_tags ff_nfc" }
local LANE_TAGS = LANE_TAGS_NAMES[1]
local NFC_OBJECTS = { "lanetag_klipper", "ff_nfc", "flsun_nfc" }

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
-- Whether a camera scan was running at the last update: LaneTag for Klipper
-- shows no web prompt while this screen holds the lease, so a scan that
-- ends with qr_error set is reported here.
local qr_was_scanning = false
local s_scale_on = helix.subject.int("scale_on", 0)
local s_scale = helix.subject.string("scale", "")
local s_can_tare = helix.subject.int("can_tare", 0)
-- The page's scale button: the station sends the weight, the bridge opens
-- the scale screen.
local s_weigh_label = helix.subject.string("weigh_label", "Send weight")
local s_compact = helix.subject.int("compact", 0)
-- Pressure advance card (LaneTag for Klipper's NFC_PA_CALIBRATE: Snapmaker U1, Creator 5)
local PA_IDLE_LINE = "Measures pressure advance for the loaded spools between prints and saves it in Spoolman"
local s_pa_show = helix.subject.int("pa_show", 0)
local s_slot_reader = helix.subject.int("slot_reader", 0)
local s_pa_running = helix.subject.int("pa_running", 0)
local s_pa_line = helix.subject.string("pa_line", PA_IDLE_LINE)
local s_tall = helix.subject.int("tall", 0)

-- The task overlay (ui/lanetag__task.xml): writing a tag, weighing a spool,
-- or waiting for a scan for one slot.
local TASK_WORKING, TASK_DONE, TASK_FAILED = 0, 1, 2
local s_task_title = helix.subject.string("task_title", "")
local s_task_msg = helix.subject.string("task_msg", "")
local s_task_state = helix.subject.int("task_state", TASK_WORKING)
local s_task_weigh = helix.subject.int("task_weigh", 0)
local s_task_grams = helix.subject.string("task_grams", "")
local s_task_send = helix.subject.int("task_send", 0)
local s_task_weigh_now = helix.subject.int("task_weigh_now", 0)
local s_task_force = helix.subject.int("task_force", 0)

-- The scale screen (ui/lanetag__scale.xml): a LaneTag Bridge's scale through
-- LaneTag for Klipper (printer.lanetag_klipper.scale), for the last scanned
-- spool: Zero, Save as empty spool, as a full spool, or its weight now.
local s_sc_title = helix.subject.string("sc_title", "")
local s_sc_grams = helix.subject.string("sc_grams", "")
local s_sc_msg = helix.subject.string("sc_msg", "")
local s_sc_weights = helix.subject.string("sc_weights", "")
local s_sc_ready = helix.subject.int("sc_ready", 0)
local s_sc_tare = helix.subject.int("sc_tare", 0)

-- The lane picker (ui/lanetag__picker.xml): one set of subjects per card.
local MAX_LANES = 16
local s_pick_hint = helix.subject.string("pick_hint", "")
local s_pick_spool = helix.subject.int("pick_spool", 0)
local s_lanes = {}
for k = 1, MAX_LANES do
    local p = "l" .. k .. "_"
    s_lanes[k] = {
        show = helix.subject.int(p .. "show", 0),
        label = helix.subject.string(p .. "label", ""),
        info = helix.subject.string(p .. "info", ""),
        color = helix.subject.int(p .. "color", 0),
        empty = helix.subject.int(p .. "empty", 0),
    }
end

-- LaneTag for Klipper 0.8+ hands its slot prompt to a screen that holds a
-- lease; the plugin renews it while it runs. If HelixScreen stops, the web
-- prompt is back within SCREEN_LEASE seconds. The lease goes through the
-- printer.lanetag_klipper.screen endpoint (printer.ff_nfc.screen in
-- LaneTag for Klipper 0.8.1 to 0.11), which leaves
-- no line in the Mainsail or Fluidd console; older versions only have the
-- NFC_SCREEN G-code, which does.
local SCREEN_CLIENT = "helixscreen"
local SCREEN_LEASE = 300
local SCREEN_RENEW_MS = 240000
local screen_gcode = false  -- the endpoint is missing: use NFC_SCREEN

-- HelixScreen 1.2 and later drives LaneTag for Klipper itself (contract 1.0): it
-- holds the lease as "helixscreen-native", draws its own lane picker and has its
-- own slot-menu items. Then this plugin takes no lease, draws no picker and
-- hides "Send last tag here", "Scan a spool for this slot" and "Write tag". The
-- tile, the page, Station Wi-Fi, the scale and the PA card stay.
local function native()
    local printer = helix.printer
    if type(printer) ~= "table" or type(printer.native) ~= "function" then return false end
    local ok, res = pcall(printer.native, "lanetag_klipper")
    return ok and res == true
end

local nfc_object = nil -- printer mode: LaneTag for Klipper's object (NFC_OBJECTS)

-- The endpoint's prefix: lanetag_klipper once the printer runs under that
-- name, else ff_nfc (also the FLSUN T1's flsun_nfc).
local function screen_endpoint()
    return nfc_object == "lanetag_klipper" and "printer.lanetag_klipper.screen"
        or "printer.ff_nfc.screen"
end

local function set_screen_lease(lease)
    if not screen_gcode then
        local res, err = helix.moonraker.call(screen_endpoint(),
            { client = SCREEN_CLIENT, lease = lease })
        if res ~= nil then return true end
        local e = tostring(err):lower()
        if not (e:find("not found", 1, true) or e:find("-32601", 1, true)) then
            return false, err
        end
        screen_gcode = true
        helix.log.debug(screen_endpoint() .. " missing; using NFC_SCREEN")
    end
    return helix.gcode("NFC_SCREEN CLIENT=" .. SCREEN_CLIENT .. " LEASE=" .. lease)
end

-- Mode state ---------------------------------------------------------------

local mode = MODE_NONE
local generation = 0 -- bumps on every restart, so stale async work stops
local subscription = nil
local poll_timer = nil
local status = {} -- printer mode: {[object] = {field = value}}
local station = { status = nil, slots = {}, last_scan_id = nil }
local last_key = nil -- identity of the scan shown, to spot a new one
local overlay = nil
local inflight = 0
local open_page -- defined with the page, below
local task_overlay = nil
local printer_picker -- defined with the picker, below
local station_picker_sync
local lease_timer = nil
local claim_queued = false
local screen_probed = false
-- Slot number -> the Spoolman spool this screen last sent there. HelixScreen
-- gives an empty slot's menu no spool, and a spool is weighed before it
-- is loaded.
local assigned = {}
local current_scan = nil -- the scan shown (show_scan)
local function remember_assign(n, spool_id)
    local id = spool_id and math.tointeger(tonumber(spool_id))
    if n and id and id > 0 then assigned[n] = id end
end

-- Whether the Station Wi-Fi has a scale (nil: not known yet). Weigh on
-- scale only shows when it does. In printer mode a timer asks the station.
local station_scale = nil
local scale_timer = nil
local SCALE_CHECK_MS = 60000
local task = nil -- {kind = "write" | "weigh" | "arm", ...} while the task overlay is up
local task_from_status   -- defined with the task overlay, below
local close_scale        -- defined with the scale screen, below
local arm_scan           -- defined with the task overlay, below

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
    current_scan = scan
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
    -- lane picker when the station waits for a slot. In printer mode the
    -- picker follows lanetag-klipper's pending scan (printer_picker).
    if not scan then return end
    if task and task.kind == "arm" then
        arm_scan(scan)
        return
    end
    -- The lane picker opening is notice enough.
    local picker_opens = scan.waiting and ((mode == MODE_STATION and helix.settings.get("open_on_scan"))
        or (mode == MODE_PRINTER and helix.settings.get("own_prompt") ~= false
            and (status[nfc_object] or {}).screen == SCREEN_CLIENT))
    if helix.settings.get("toast_on_scan") and not picker_opens then
        helix.ui.toast("LaneTag: " .. (scan.title ~= "" and scan.title or "tag scanned"), "info")
    end
    if mode == MODE_STATION and scan.waiting and helix.settings.get("open_on_scan") then
        station_picker_sync(true)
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

-- A LaneTag Bridge's scale on the page's scale card (status field "scale",
-- LaneTag for Klipper 0.15 and later; nil without a scale on the reader).
local function scale_text(scale)
    if scale.grams then
        return string.format("%.0f g%s", scale.grams, scale.settled and "" or " ...")
    elseif scale.needs_zero then
        return "Empty the scale and tap Zero"
    elseif scale.state == "connected" and scale.calibrated == false then
        return "Not calibrated"
    end
    return "Scale " .. tostring(scale.state or "off")
end

local function bridge_scale_line(scale)
    if type(scale) ~= "table" or nfc_object ~= "lanetag_klipper" then
        s_scale_on:set(0)
        return
    end
    local text = scale_text(scale)
    if type(scale.sent) == "table" and trim(scale.sent.message) ~= "" then
        text = text .. " - " .. trim(scale.sent.message)
    end
    s_scale_on:set(1)
    s_scale:set(text)
    s_can_tare:set(scale.state == "connected" and 1 or 0)
    s_weigh_label:set("Weigh...")
end

-- Whether the reader is a LaneTag Bridge with a scale.
local function bridge_scale()
    if mode ~= MODE_PRINTER or nfc_object ~= "lanetag_klipper" then return false end
    return type((status[nfc_object] or {}).scale) == "table"
end

-- LaneTag for Klipper's scale endpoint. hold: while this screen weighs, no
-- weight goes to Spoolman on its own (an empty spool set down for "empty"
-- isn't the spool's weight); every poll renews it.
local SCALE_HOLD = 15
local function scale_call(params)
    params = params or {}
    params.hold = SCALE_HOLD
    local res, err = helix.moonraker.call("printer.lanetag_klipper.scale", params)
    if type(res) == "table" and type(res.result) == "table" then res = res.result end
    if type(res) ~= "table" then return nil, trim(err ~= nil and tostring(err) or "no answer") end
    return res
end

local function pa_refresh(nfc)
    local pa = type(nfc.pressure_advance) == "table" and nfc.pressure_advance or {}
    local cal = type(pa.calibration) == "table" and pa.calibration or {}
    s_pa_show:set(pa.calibrate == true and 1 or 0)
    s_pa_running:set(cal.running == true and 1 or 0)
    local line = trim(cal.message)
    s_pa_line:set(line ~= "" and line or PA_IDLE_LINE)
end

local function printer_refresh(first)
    local lt = status[LANE_TAGS] or {}
    local nfc = nfc_object and status[nfc_object] or {}
    pa_refresh(nfc)
    s_slot_reader:set(nfc.slot_reader == true and 1 or 0)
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
    if qr_was_scanning and not nfc.qr_scanning and trim(nfc.qr_error) ~= "" then
        helix.ui.toast("QR label: " .. trim(nfc.qr_error), "error")
    end
    qr_was_scanning = nfc.qr_scanning == true
    s_qr_label:set(nfc.qr_scanning and "Stop QR" or "QR label")

    task_from_status(nfc.write)
    bridge_scale_line(nfc.scale)

    local last = nfc.last
    local pending = nfc.pending == true
    if type(last) ~= "table" then
        update_scan(nil, first)
        printer_picker(nfc)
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
    printer_picker(nfc)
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

-- printer.objects.query, as {object = {field = value}}. The answer is the
-- whole JSON-RPC message ({"result": {"status": {...}}}) on HelixScreen 1.2;
-- take the status map from any layer.
local function query_status(want)
    local res, err = helix.moonraker.query(want)
    local found = res
    if type(found) == "table" and type(found.result) == "table" then found = found.result end
    if type(found) == "table" and type(found.status) == "table" then found = found.status end
    return type(found) == "table" and found or nil, res, err
end

local function start_printer(objects)
    mode = MODE_PRINTER
    s_mode:set(MODE_PRINTER)
    -- The first one found: LaneTag for Klipper 0.12+ also answers as
    -- ff_nfc (an alias for older screens), and the new name has more.
    for _, name in ipairs(NFC_OBJECTS) do
        if objects[name] then
            nfc_object = name
            break
        end
    end
    local want = { [LANE_TAGS] = true }
    if nfc_object then
        want[nfc_object] = { "enabled", "reader", "state", "error", "pending", "qr_scanning", "qr_error", "last",
                             "screen", "choices", "write", "pressure_advance", "slot_reader",
                             "slot_write", "scale" }
    end
    local first = true
    subscription = helix.moonraker.subscribe(want, function(update, snapshot)
        if first then
            local names = {}
            for name in pairs(update or {}) do names[#names + 1] = name end
            helix.log.debug("first status: " .. table.concat(names, ", "))
        end
        merge(update, snapshot)
        if snapshot then screen_probed = false end
        if snapshot and not status[LANE_TAGS] then
            s_reader:set("LaneTag for Klipper is not loaded (Klipper not ready?)")
            s_reader_ok:set(2)
        end
        printer_refresh(first)
        first = false
    end)
end

-- Lane spool restore (a stopgap until HelixScreen waits out a blink) -------
-- With Keep Spool Info on Eject off, HelixScreen drops a lane's spool the
-- moment the lane reads empty. The Creator 5's IFS reads its slots empty for
-- a few seconds after Klipper starts, so a reboot loses the spool of every
-- slot but the loaded one. Z-Mod keeps each slot's spool in the
-- afc_spool_lane<n> variable and drops it only when the slot stays empty
-- for 30 s or takes other filament. While a slot holds filament and Z-Mod
-- still names its spool, a lane_data record without a spool gets it back;
-- HelixScreen reads lane_data again within 10 s and fills in the rest from
-- Spoolman.
local RESTORE_MS = 15000
local restore_timer = nil

local function spool_number(v)
    local id = math.tointeger(tonumber(v))
    return id and id > 0 and id or nil
end

local function restore_lane_spools()
    local found = query_status({
        webhooks = { "state" },
        save_variables = { "variables" },
        zmod_color = { "slots" },
    })
    if not found then return end
    local ready = type(found.webhooks) == "table" and found.webhooks.state == "ready"
    local slots = type(found.zmod_color) == "table" and found.zmod_color.slots
    local sv = type(found.save_variables) == "table" and found.save_variables.variables
    if not ready or type(slots) ~= "table" or type(sv) ~= "table" then return end

    local wanted = {} -- lane index (0-based) -> spool Z-Mod names for it
    for i, slot in ipairs(slots) do
        local spool = spool_number(sv["afc_spool_lane" .. i])
        if type(slot) == "table" and slot.hasFilament == true and spool then
            wanted[tostring(i - 1)] = spool
        end
    end
    if next(wanted) == nil then return end

    local res, err = helix.moonraker.call("server.database.get_item", { namespace = "lane_data" })
    if res == nil then
        helix.log.debug("lane_data not read: " .. tostring(err))
        return
    end
    if type(res.result) == "table" then res = res.result end
    local records = type(res.value) == "table" and res.value or {}
    for key, rec in pairs(records) do
        local lane = type(rec) == "table" and tostring(rec.lane or "") or ""
        local spool = wanted[lane]
        if spool and not spool_number(rec.spool_id) then
            rec.spool_id = spool
            local ok, perr = helix.moonraker.call("server.database.post_item",
                { namespace = "lane_data", key = key, value = rec })
            if ok ~= nil then
                helix.log.info("lane " .. lane .. " lost its spool while it held filament; "
                    .. "restored Spoolman spool " .. spool .. " from Z-Mod")
            else
                helix.log.warn("lane " .. lane .. " spool not restored: " .. tostring(perr))
            end
        end
    end
end

local function start_restore()
    if helix.settings.get("restore_lane_spools") == false then return end
    local gen = generation
    local function tick()
        if gen == generation and mode == MODE_PRINTER then restore_lane_spools() end
    end
    tick()
    restore_timer = helix.timer.every(RESTORE_MS, tick)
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
    station_scale = type(scale) == "table" and scale.enabled == true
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
        s_weigh_label:set("Send weight")
    else
        s_scale_on:set(0)
    end

    task_from_status(st.write)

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
    station_picker_sync(false)
end

-- The lane picker ---------------------------------------------------------------
--
-- One overlay for both sources. Printer mode fills it from lanetag-klipper's
-- the plugin object's choices while a scan waits; station mode from the station's
-- /api/slots. A tap on card k assigns picker_slots[k].

local picker = nil       -- overlay handle while open
local picker_slots = {}  -- card k -> the source's slot number
local picker_labels = {}
-- The same cards list USB ports for "Reader port" (LaneTag for Klipper
-- 0.15+): card k -> port path. Nil while the picker shows lanes.
local picker_ports = nil
local try_port           -- defined with the handlers, below
local cancel_scan        -- defined with the handlers, below

local function fill_picker(slots, hint, can_spool)
    picker_slots, picker_labels = {}, {}
    for k = 1, MAX_LANES do
        local sl, ls = slots[k], s_lanes[k]
        if type(sl) == "table" and tonumber(sl.slot) then
            local n = math.tointeger(tonumber(sl.slot)) or 0
            local label = trim(sl.label)
            if label == "" then label = "Slot " .. n end
            local material = trim(sl.material)
            local loaded = sl.loaded == true
            picker_slots[k], picker_labels[k] = n, label
            ls.label:set(label)
            ls.info:set(loaded and (material ~= "" and material or "Loaded") or "")
            ls.color:set(loaded and color_index(sl.color) or 0)
            ls.empty:set(loaded and 0 or 1)
            ls.show:set(1)
        else
            ls.show:set(0)
        end
    end
    s_pick_hint:set(hint or "")
    s_pick_spool:set(can_spool and 1 or 0)
end

local function picker_open()
    return picker ~= nil and picker.is_open()
end

local function open_picker()
    if picker_open() or native() then return end
    picker = helix.ui.overlay("lanetag__picker", {
        on_close = function(how)
            picker = nil
            -- Backing out of the picker is the prompt's Cancel.
            if how == "user" then cancel_scan() end
        end,
    })
end

local function close_picker()
    if picker_open() then picker.close() end
    picker = nil
    picker_ports = nil
end

local function load_slots()
    local gen = generation
    s_pick_hint:set("Reading the printer's slots...")
    local q = ""
    local idx = station_printer()
    if idx then q = "?printer=" .. idx end
    local data, err = http("GET", "/api/slots" .. q)
    if gen ~= generation then return end
    if not data then
        s_pick_hint:set("Slots: " .. err)
        return
    end
    if data.ok == false then
        s_pick_hint:set("Slots: " .. trim(data.error))
        return
    end
    local slots = data.slots or {}
    fill_picker(slots, #slots > 0 and "Choose the slot for this spool" or "The printer reports no slots", false)
end

station_picker_sync = function(open)
    if open then
        open_picker()
        load_slots()
    elseif picker_open() and s_waiting:get() ~= 1 then
        close_picker()
    end
end

-- Printer mode: hold the screen lease and follow the pending scan.
local function want_screen()
    return mode == MODE_PRINTER and helix.settings.get("own_prompt") ~= false and not native()
end

local function claim_screen()
    claim_queued = false
    if not want_screen() then return end
    local ok, err = set_screen_lease(SCREEN_LEASE)
    if not ok then helix.log.warn("screen lease failed: " .. tostring(err)) end
end

printer_picker = function(nfc)
    if nfc.screen == nil then
        -- Either LaneTag for Klipper before 0.8 (web prompt only), or the
        -- snapshot came before Klipper was ready and updates carry only
        -- fields that change. Ask once.
        if nfc.state ~= nil and not screen_probed and nfc_object then
            screen_probed = true
            local gen, obj = generation, nfc_object
            helix.timer.after(10, function()
                local found = query_status({ [obj] = { "screen", "choices", "pending" } })
                if gen ~= generation or not found or type(found[obj]) ~= "table" then return end
                if found[obj].screen == nil then return end
                merge({ [obj] = found[obj] }, false)
                printer_refresh(false)
            end)
        end
        return
    end
    if native() then
        -- A lease this plugin took before HelixScreen said so goes back.
        if lease_timer then
            lease_timer:cancel()
            lease_timer = nil
        end
        if nfc.screen == SCREEN_CLIENT and not claim_queued then
            claim_queued = true
            helix.timer.after(10, function()
                claim_queued = false
                set_screen_lease(0)
            end)
        end
        if picker_open() then close_picker() end
        return
    end
    if want_screen() then
        local starting = lease_timer == nil
        if starting then lease_timer = helix.timer.every(SCREEN_RENEW_MS, claim_screen) end
        -- Claim now on start (an old lease may be about to run out) and when
        -- it is not ours (Klipper restarted, or the lease ran out).
        if (starting or nfc.screen ~= SCREEN_CLIENT) and not claim_queued then
            claim_queued = true
            helix.timer.after(10, claim_screen)
        end
    end
    local choices = nfc.choices
    if task and (task.kind == "arm" or task.kind == "assigning") then
        if picker_open() then close_picker() end
    elseif nfc.pending == true and nfc.screen == SCREEN_CLIENT and type(choices) == "table" then
        fill_picker(choices.slots or {}, trim(choices.hint), choices.create_spool == true)
        open_picker()
    elseif mode == MODE_PRINTER and picker_open() then
        close_picker()
    end
end

local function assign_station_slot(slot)
    local data, err = http("POST", "/api/assign", station_body({ slot = slot }))
    if not data then
        helix.ui.toast("Assign failed: " .. err, "error")
        return false
    end
    helix.ui.toast(data.message and data.message ~= "" and data.message or ("Sent to slot " .. slot),
        data.ok == false and "error" or "success")
    return data.ok ~= false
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

local function stop(release)
    generation = generation + 1
    if subscription then subscription:cancel() end
    if poll_timer then poll_timer:cancel() end
    if scale_timer then scale_timer:cancel() end
    scale_timer, station_scale = nil, nil
    if restore_timer then restore_timer:cancel() end
    restore_timer = nil
    if lease_timer then
        lease_timer:cancel()
        -- Hand the prompt back to the web UI. Not on unload: no Moonraker
        -- calls there, and the lease runs out by itself.
        if release then set_screen_lease(0) end
    end
    lease_timer, claim_queued, screen_probed = nil, false, false
    close_picker()
    close_scale()
    if task_overlay and task_overlay.is_open() then task_overlay.close() end
    task, task_overlay = nil, nil
    subscription, poll_timer, nfc_object = nil, nil, nil
    status, station = {}, { status = nil, slots = {} }
    last_key = nil
    set_error("")
    s_scale_on:set(0)
    s_weigh_label:set("Send weight")
    s_slot_reader:set(0)
    show_scan(nil)
end

local function start()
    stop(true)
    local gen = generation
    local source = helix.settings.get("source") or "Auto"
    local objects = {}
    if source ~= "Station Wi-Fi" then
        -- Klipper leaves out objects it does not have, so the answer names
        -- the ones that are there.
        local want = {}
        for _, name in ipairs(LANE_TAGS_NAMES) do want[name] = { "version" } end
        for _, name in ipairs(NFC_OBJECTS) do want[name] = { "state" } end
        want.zmod_color = { "total_tools" } -- Z-Mod: the lane spool restore
        local found, res, err = query_status(want)
        if gen ~= generation then return end
        -- An object Klipper does not have comes back empty.
        if found then
            for name, fields in pairs(found) do
                if type(fields) == "table" and next(fields) ~= nil then objects[name] = true end
            end
        end
        for i = #LANE_TAGS_NAMES, 1, -1 do
            if objects[LANE_TAGS_NAMES[i]] then LANE_TAGS = LANE_TAGS_NAMES[i] end
        end
        helix.log.debug("LaneTag for Klipper objects: " .. (helix.json.encode(res or {}):sub(1, 200))
            .. (err and (" error " .. tostring(err)) or ""))
    end
    if source ~= "Station Wi-Fi" and objects[LANE_TAGS] then
        start_printer(objects)
        if objects.zmod_color then start_restore() end
        if station_base() then
            -- Tags come from LaneTag for Klipper; the station only weighs.
            local function check_scale()
                local st = http("GET", "/api/status")
                if gen ~= generation then return end
                -- An unreachable station keeps what was known.
                if st then station_scale = type(st.scale) == "table" and st.scale.enabled == true end
            end
            check_scale()
            scale_timer = helix.timer.every(SCALE_CHECK_MS, check_scale)
        end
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
        on_close = function() overlay = nil end,
    })
end

helix.ui.on("open", function() open_page() end)

-- Card k of the lane picker
helix.ui.on("lane", function(arg)
    local k = tonumber(arg)
    if picker_ports then
        local port = k and picker_ports[k]
        close_picker()
        if port then try_port(port) end
        return
    end
    local slot = k and picker_slots[k]
    if not slot then return end
    local label = picker_labels[k] or ("slot " .. slot)
    close_picker()
    if mode == MODE_PRINTER then
        if gcode("NFC_ASSIGN SLOT=" .. slot) then
            remember_assign(slot, current_scan and current_scan.spool_id)
            helix.ui.toast("Sent " .. s_title:get() .. " to " .. label, "success")
        end
    elseif mode == MODE_STATION then
        if assign_station_slot(slot) then remember_assign(slot, current_scan and current_scan.spool_id) end
        poll()
    end
end)

helix.ui.on("pick_cancel", function()
    local ports = picker_ports
    close_picker()
    if not ports then cancel_scan() end
end)

helix.ui.on("rescan", function()
    if mode == MODE_PRINTER then
        if gcode("NFC_RESCAN") then helix.ui.toast("Reading the tag again", "info") end
    elseif mode == MODE_STATION then
        local ok, err = http("POST", "/api/rescan", {})
        helix.ui.toast(ok and "Reading the tag again" or ("Rescan failed: " .. err), ok and "info" or "error")
    end
end)

cancel_scan = function()
    if mode == MODE_PRINTER then
        gcode("NFC_CANCEL")
    elseif mode == MODE_STATION then
        local ok, err = http("POST", "/api/cancel", station_body({}))
        if not ok then helix.ui.toast("Cancel failed: " .. err, "error") end
        poll()
    end
end

helix.ui.on("cancel", function() cancel_scan() end)

-- Printer mode: NFC_PROMPT makes the last tag wait for a slot again. With
-- the screen lease the picker opens from the status that follows; without
-- it lanetag-klipper shows its own prompt.
helix.ui.on("pick_slot", function()
    if mode == MODE_PRINTER then
        local nfc = nfc_object and status[nfc_object] or {}
        if nfc.pending == true and nfc.screen == SCREEN_CLIENT then
            printer_picker(nfc)
        else
            gcode("NFC_PROMPT")
        end
    elseif mode == MODE_STATION then
        station_picker_sync(true)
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

-- Reader port: LaneTag for Klipper only opens readers that say what they
-- are by itself; a reader on a USB-serial chip is picked once here (README
-- "Reader port"). Only the picked port is tried, and kept.
local port_timer = nil

local function ports_call(params)
    local res, err = helix.moonraker.call("printer.lanetag_klipper.ports", params or {})
    if type(res) == "table" and type(res.result) == "table" then res = res.result end
    if type(res) ~= "table" then return nil, trim(err ~= nil and tostring(err) or "no answer") end
    return res
end

try_port = function(port)
    local res, err = ports_call({ port = port, role = "reader" })
    if not res then
        helix.ui.toast("Reader port: " .. tostring(err), "error")
        return
    end
    local id = type(res.find) == "table" and res.find.id
    helix.ui.toast("Trying " .. port .. " ...", "info")
    if port_timer then port_timer:cancel() end
    local tries = 0
    port_timer = helix.timer.every(1000, function()
        tries = tries + 1
        local now = ports_call({})
        local find = now and now.find
        if type(find) == "table" and find.id == id and (find.state == "done" or find.state == "failed") then
            port_timer:cancel()
            port_timer = nil
            helix.ui.toast(find.state == "done" and ("Reader: " .. trim(find.message))
                           or ("Nothing found: " .. trim(find.message)), find.state == "done" and "success" or "error")
        elseif tries >= 30 then
            port_timer:cancel()
            port_timer = nil
        end
    end)
end

local function port_note(p)
    if p.role then return "the " .. p.role end
    if p.in_use then return "in use" end
    if p.auto then return "found by itself" end
    return ""
end

helix.ui.on("ports", function()
    if mode ~= MODE_PRINTER then return end
    local res, err = ports_call({})
    if not res then
        helix.ui.toast("Reader port needs LaneTag for Klipper 0.15 or later (" .. tostring(err) .. ")", "error")
        return
    end
    if type(res.reader) == "table" and res.reader.source == "config" then
        helix.ui.toast("The reader's port is set in the config (device:)", "info")
        return
    end
    local slots, ports = {}, {}
    for _, p in ipairs(res.ports or {}) do
        if type(p) == "table" and not p.excluded and (not p.in_use or p.role == "reader")
                and p.role ~= "scale" and #slots < MAX_LANES then
            local name = trim(p.product) ~= "" and trim(p.product) or (tostring(p.vid) .. ":" .. tostring(p.pid))
            local note = port_note(p)
            slots[#slots + 1] = { slot = #slots + 1, label = name, loaded = true,
                                  material = tostring(p.path) .. (note ~= "" and (" - " .. note) or "") }
            ports[#slots] = p.path
        end
    end
    close_picker()
    fill_picker(slots, #slots > 0 and "Pick the reader's USB port: only that port is tried, and kept"
                or "No free USB serial ports", false)
    picker_ports = ports
    picker = helix.ui.overlay("lanetag__picker", {
        on_close = function() picker = nil; picker_ports = nil end,
    })
end)

helix.ui.on("toggle_enabled", function()
    if mode ~= MODE_PRINTER then return end
    gcode(s_enabled:get() == 1 and "NFC_DISABLE" or "NFC_ENABLE")
end)

helix.ui.on("tare", function()
    if bridge_scale() then
        local res, err = scale_call({ action = "tare" })
        if not res then helix.ui.toast("Zero failed: " .. err, "error") end
        return
    end
    if mode ~= MODE_STATION then return end
    local data, err = http("POST", "/api/scale", { tare = true })
    helix.ui.toast(data and "Scale zeroed" or ("Tare failed: " .. err), data and "success" or "error")
end)

local open_scale -- the scale screen, below

helix.ui.on("weigh", function()
    if bridge_scale() then
        open_scale()
        return
    end
    if mode ~= MODE_STATION then return end
    local data, err = http("POST", "/api/scale", {})
    if not data then
        helix.ui.toast("Send failed: " .. err, "error")
    else
        helix.ui.toast(trim(data.message) ~= "" and data.message or "Weight sent", data.ok == false and "error" or "success")
    end
    poll()
end)

-- The scale screen (LaneTag Bridge) --------------------------------------------
--
-- For the last scanned spool, like LaneTag for Klipper's scale page
-- (/server/lanetag/scale): Zero, and save the weight on the scale as the
-- empty spool, as a full spool, or as it is now. Saving runs in LaneTag for
-- Klipper; the answer's "action" says when it is done.

local scale_overlay = nil
local scale_timer_ui = nil
local scale_waiting = nil -- {id, label} of the command sent, until done
local SCALE_LABELS = { tare = "Zero", empty = "Save as empty spool", full = "Save as full spool",
                       current = "Save current weight" }

local function grams_text(v)
    return v and string.format("%.0f g", v) or "-"
end

local function scale_show(v)
    local sc = type(v.scale) == "table" and v.scale or nil
    local last = type(v.last) == "table" and v.last or nil
    local spool_id = last and last.spool_id
    -- LaneTag for Klipper without Spoolman: local spools (string ids), and
    -- local_new for a tag whose first saved weight adds one.
    local is_local = last and last.tracker == "lanetag"
    local local_new = last and last.local_new == true
    if last then
        local ref = ""
        if spool_id then
            ref = is_local and (" (local spool " .. tostring(spool_id) .. ")")
                or (" (#" .. tostring(math.tointeger(spool_id) or spool_id) .. ")")
        end
        s_sc_title:set(trim(last.title) .. ref)
    else
        s_sc_title:set("No spool scanned yet")
    end
    s_sc_grams:set(sc and sc.grams and string.format("%.0f g%s", sc.grams, sc.settled and "" or " ...") or "")
    local sp = last and type(last.spool) == "table" and last.spool or {}
    local fil = last and type(last.filament) == "table" and last.filament or {}
    if spool_id then
        local empty = sp.spool_weight or fil.spool_weight
        local full = sp.initial_weight or fil.weight
        s_sc_weights:set("Empty spool " .. grams_text(empty) .. "   Full " .. grams_text(full)
            .. "   Left " .. grams_text(sp.remaining_weight))
    else
        s_sc_weights:set("")
    end

    local msg
    if not sc then
        msg = "The reader has no scale (set it up on the LaneTag scale page)"
    elseif sc.state ~= "connected" then
        msg = "Scale " .. tostring(sc.state or "off") .. (trim(sc.error) ~= "" and (": " .. trim(sc.error)) or "")
    elseif sc.needs_zero then
        msg = "Empty the scale and tap Zero"
    elseif sc.calibrated == false then
        msg = "The scale is not calibrated (LaneTag scale page)"
    elseif not last then
        msg = "Scan the spool's tag, then put it on the scale"
    elseif not spool_id and local_new then
        msg = "No Spoolman: the first weight you save keeps this spool on the printer"
    elseif not spool_id then
        msg = "This spool is not in Spoolman: add it first"
    elseif not sc.settled or not sc.grams then
        msg = "Waiting for the weight to settle..."
    else
        msg = "Empty spool, a full spool, or the spool as it is now?"
    end
    local busy = scale_waiting ~= nil
    local a = type(v.action) == "table" and v.action or nil
    if scale_waiting and a and a.id == scale_waiting.id then
        if a.state == "running" then
            msg = scale_waiting.label .. "..."
        else
            local ok = a.state == "done"
            -- LaneTag for Klipper 0.15+ says what went to Spoolman.
            local detail = trim(a.message)
            if detail == "" then detail = ok and "done" or "failed" end
            local text = scale_waiting.label .. ": " .. detail
            helix.ui.toast(text, ok and "success" or "error")
            msg = text
            scale_waiting, busy = nil, false
        end
    end
    s_sc_msg:set(msg)
    local connected = sc ~= nil and sc.state == "connected"
    s_sc_tare:set(connected and not busy and 1 or 0)
    s_sc_ready:set(connected and not busy and (spool_id ~= nil or local_new) and sc.settled == true
        and sc.grams ~= nil and 1 or 0)
end

local function scale_poll()
    if not scale_overlay then return end
    local gen = generation
    local v, err = scale_call(nil)
    if gen ~= generation or not scale_overlay then return end
    if not v then
        s_sc_ready:set(0)
        s_sc_msg:set("LaneTag for Klipper: " .. err)
        return
    end
    scale_show(v)
end

close_scale = function()
    if scale_timer_ui then scale_timer_ui:cancel() end
    scale_timer_ui, scale_waiting = nil, nil
    if scale_overlay and scale_overlay.is_open() then scale_overlay.close() end
    scale_overlay = nil
end

open_scale = function()
    if scale_overlay and scale_overlay.is_open() then return end
    s_sc_title:set("")
    s_sc_grams:set("")
    s_sc_weights:set("")
    s_sc_msg:set("Reading the scale...")
    s_sc_ready:set(0)
    s_sc_tare:set(0)
    scale_waiting = nil
    scale_overlay = helix.ui.overlay("lanetag__scale", {
        on_close = function()
            scale_overlay = nil
            if scale_timer_ui then scale_timer_ui:cancel() end
            scale_timer_ui, scale_waiting = nil, nil
        end,
    })
    scale_poll()
    scale_timer_ui = helix.timer.every(1000, scale_poll)
end

local function scale_act(action)
    if not scale_overlay or scale_waiting then return end
    local label = SCALE_LABELS[action]
    local v, err = scale_call({ action = action })
    if not v then
        helix.ui.toast(label .. ": " .. err, "error")
        return
    end
    if type(v.action) == "table" then scale_waiting = { id = v.action.id, label = label } end
    scale_show(v)
end

for action in pairs(SCALE_LABELS) do
    helix.ui.on("sc_" .. action, function() scale_act(action) end)
end
helix.ui.on("sc_close", function() close_scale() end)
helix.ui.on("scale", function() if bridge_scale() then open_scale() end end)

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

-- A printer whose readers sit in the slots (the Snapmaker U1) reads a spool
-- as it loads: Scan for this slot reads that slot's own reader again
-- (NFC_RESCAN SLOT=n), and Write tag writes the tag of the spool in that
-- slot (NFC_WRITE SLOT=n) where LaneTag for Klipper offers it (slot_write).
local function slot_reader()
    if mode ~= MODE_PRINTER then return false end
    local nfc = nfc_object and status[nfc_object] or {}
    return nfc.slot_reader == true
end

local function slot_write()
    local nfc = nfc_object and status[nfc_object] or {}
    return slot_reader() and nfc.slot_write == true
end

local function slot_target(ctx)
    -- printer mode: which NFC_ASSIGN argument names this slot
    local label = trim(ctx.label)
    if label:match("^lane%d+$") then return "LANE=" .. label end
    local n = slot_number(ctx)
    return n and ("SLOT=" .. n) or nil
end

helix.ui.on("can_assign_here", function(ctx)
    if native() or mode == MODE_NONE or s_has_last:get() ~= 1 then return false end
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
            remember_assign(slot_number(ctx), current_scan and current_scan.spool_id)
            helix.ui.toast("Sent " .. s_title:get() .. " to " .. trim(ctx.label), "success")
        end
    elseif mode == MODE_STATION then
        local n = slot_number(ctx)
        if n and assign_station_slot(n) then remember_assign(n, current_scan and current_scan.spool_id) end
    end
end)

-- Filament slot menu: write a tag, weigh, scan for this slot -------------------
--
-- One overlay follows each task. A tag write runs in LaneTag for Klipper
-- (NFC_WRITE, status lanetag_klipper.write) or on the station (/api/write, status
-- write); weighing reads the station's scale and stores the weight in
-- Spoolman through Moonraker; "scan for this slot" sends the next scan there.

local ARM_SECONDS = 60
local task_timer = nil

local function task_set(state, msg)
    s_task_state:set(state)
    if msg then s_task_msg:set(msg) end
end

local function end_task_timer()
    if task_timer then task_timer:cancel() end
    task_timer = nil
end

local function close_task()
    end_task_timer()
    task = nil
    if task_overlay and task_overlay.is_open() then task_overlay.close() end
    task_overlay = nil
end

local cancel_task

local function open_task(t, title, msg)
    end_task_timer()
    task = t
    s_task_title:set(title)
    s_task_msg:set(msg or "")
    s_task_state:set(TASK_WORKING)
    s_task_weigh:set(t.kind == "weigh" and 1 or 0)
    s_task_grams:set("")
    s_task_send:set(0)
    s_task_weigh_now:set(0)
    s_task_force:set(0)
    if task_overlay and task_overlay.is_open() then return end
    task_overlay = helix.ui.overlay("lanetag__task", {
        on_close = function(how)
            task_overlay = nil
            if how == "user" then cancel_task() end
        end,
    })
end

local function write_format()
    -- OpenPrintTag only fits ISO 15693 tags; "auto" writes it there and
    -- OpenSpool on NTAGs.
    return helix.settings.get("tag_format") == "OpenPrintTag" and "auto" or "openspool"
end

local function param(value)
    -- A G-code parameter value: no quotes or comment characters, and
    -- spaces kept by quoting.
    value = trim(value):gsub('["#;*\n\r]', "")
    if value:find("%s") then return '"' .. value .. '"' end
    return value
end

-- A write refused because the tag holds another vendor's data (Elegoo,
-- Anycubic, ...) that a forced write may replace: that vendor's name, else
-- nil. Only backends that offer force say so (LaneTag for Klipper: "FORCE=1",
-- the station: "Vendor tags to Overwrite"), so older ones get no button.
local function vendor_refusal(msg)
    if not (msg:find("FORCE=1", 1, true) or msg:find("Vendor tags to Overwrite", 1, true)) then return nil end
    return msg:match("This tag holds (.-) data")
end

-- lanetag_klipper.write or the station's write, while a write task is up.
task_from_status = function(w)
    if not task or task.kind ~= "write" or type(w) ~= "table" then return end
    local state = w.state
    if state == "waiting" then
        task.seen = true
        local msg = trim(w.message)
        local vendor = not task.force and vendor_refusal(msg)
        s_task_force:set(vendor and 1 or 0)
        if vendor then
            msg = "This tag holds " .. vendor .. " data. Tap Overwrite to write over it (the " .. vendor
                .. " data is lost), or hold another tag to the reader."
        end
        task_set(TASK_WORKING, msg ~= "" and msg or "Hold a tag to the reader")
        return
    end
    s_task_force:set(0)
    -- A done/failed from an earlier write is not this one's.
    if not task.seen then return end
    if state == "done" then
        local msg = trim(w.message)
        if msg == "" then msg = "Written" end
        task_set(TASK_DONE, msg .. ". The tag is ready.")
        task.kind = "written"
    elseif state == "failed" then
        local msg = trim(w.message)
        -- A slot reader ends the write on a refused tag (its slot holds one
        -- spool); a vendor tag may still be overwritten from here.
        local vendor = task.slot and not task.force and vendor_refusal(msg)
        if vendor then
            s_task_force:set(1)
            task_set(TASK_FAILED, "This tag holds " .. vendor .. " data. Tap Overwrite to write over it"
                .. " (the " .. vendor .. " data is lost).")
            return
        end
        task_set(TASK_FAILED, msg ~= "" and msg or "The write failed")
        task.kind = "written"
    end
end

-- force: overwrite another vendor's data (the Overwrite button).
local function start_write(ctx, force)
    local title = "Write a tag for " .. trim(ctx.label)
    local t = { kind = "write", seen = false, ctx = ctx, force = force or nil }
    if slot_write() then t.slot = slot_number(ctx) end
    if mode == MODE_PRINTER then
        local script
        if ctx.spool_id then
            script = "NFC_WRITE SPOOL=" .. math.tointeger(ctx.spool_id)
        else
            script = "NFC_WRITE MATERIAL=" .. param(ctx.material)
            local hex = trim(ctx.color):gsub("^#", "")
            if hex:match("^%x%x%x%x%x%x") then script = script .. " COLOR=" .. hex:sub(1, 6) end
            if trim(ctx.brand) ~= "" then script = script .. " BRAND=" .. param(ctx.brand) end
        end
        script = script .. " FORMAT=" .. write_format()
        if force then script = script .. " FORCE=1" end
        if t.slot then script = script .. " SLOT=" .. t.slot end
        open_task(t, title, "Starting...")
        local ok, err = helix.gcode(script)
        if not ok then task_set(TASK_FAILED, tostring(err or "NFC_WRITE failed")) end
    elseif mode == MODE_STATION then
        open_task(t, title, "Starting...")
        local data, err = http("POST", "/api/write",
            { spool = math.tointeger(ctx.spool_id), format = write_format(), force = force or nil })
        if not data or data.ok == false then
            task_set(TASK_FAILED, "Write failed: " .. tostring(err or trim(data and (data.error or data.message))))
            return
        end
        task.seen = true
        task_set(TASK_WORKING, "Hold a tag to the station's reader")
        poll()
    end
end

-- Weighing: the station's scale, then Spoolman's "measure" (gross weight;
-- Spoolman takes the empty spool off).
--
-- The scale: the bridge's through LaneTag for Klipper (task.bridge), else
-- the station's. Both come out as {enabled, state, grams, settled,
-- needs_zero, calibrated, can_tare}.
local function read_scale(bridge)
    if bridge then
        local v, err = scale_call(nil)
        if not v then return nil, "LaneTag for Klipper: " .. err end
        local sc = v.scale
        if type(sc) ~= "table" then return { enabled = false } end
        return { enabled = true, state = sc.state, grams = sc.grams, settled = sc.settled == true,
                 needs_zero = sc.needs_zero, calibrated = sc.calibrated ~= false,
                 can_tare = sc.state == "connected" }
    end
    local st, err = http("GET", "/api/status")
    if not st then return nil, "Station not reachable: " .. err end
    station_scale = type(st.scale) == "table" and st.scale.enabled == true
    return type(st.scale) == "table" and st.scale or { enabled = false }
end

local function weigh_poll()
    if not task or task.kind ~= "weigh" then return end
    local gen = generation
    local bridge = task.bridge
    local scale, err = read_scale(bridge)
    if gen ~= generation or not task or task.kind ~= "weigh" then return end
    if not scale then
        task.grams = nil
        s_task_send:set(0)
        s_task_msg:set(err)
        return
    end
    if not scale.enabled then
        task.grams = nil
        s_task_send:set(0)
        s_task_grams:set("")
        s_task_msg:set(bridge and "The reader has no scale (LaneTag scale page)"
            or "The station has no scale (LaneTag Station Wi-Fi settings)")
        return
    end
    s_can_tare:set(scale.can_tare and 1 or 0)
    if scale.grams then
        task.grams = scale.settled and scale.grams or nil
        s_task_grams:set(string.format("%.0f g%s", scale.grams, scale.settled and "" or " ..."))
        s_task_send:set(scale.settled and scale.grams > 0 and 1 or 0)
        s_task_msg:set(scale.settled and "Put the whole spool on the scale, then Save."
            or "Waiting for the weight to settle...")
    else
        task.grams = nil
        s_task_send:set(0)
        s_task_grams:set("")
        if scale.needs_zero then
            s_task_msg:set("Empty the scale and tap Zero")
        elseif scale.state == "connected" and not scale.calibrated then
            s_task_msg:set("The scale is not calibrated (" .. (bridge and "LaneTag scale page" or "station web page") .. ")")
        else
            s_task_msg:set("Scale " .. tostring(scale.state or "off"))
        end
    end
end

local function start_weigh(id, label)
    -- The bridge's scale when the reader has one, else the station's.
    open_task({ kind = "weigh", spool = id, bridge = bridge_scale() }, "Weigh spool #" .. id .. " (" .. label .. ")",
        "Reading the scale...")
    weigh_poll()
    task_timer = helix.timer.every(1000, weigh_poll)
end

-- Scan for this slot: the next new scan goes to it.
arm_scan = function(scan)
    local t = task
    end_task_timer()
    local target, n, label = t.target, t.slot, t.label
    task.kind = "assigning"
    if mode == MODE_PRINTER then
        -- In a timer: the status update that brought the scan is still running.
        helix.timer.after(10, function()
            local script = "NFC_ASSIGN " .. target
            if not scan.waiting then script = "NFC_PROMPT\n" .. script end
            local ok, err = helix.gcode(script)
            if task == t then t.kind = "armed_done" end
            if task ~= t then return end
            if ok then
                remember_assign(n, scan.spool_id)
                task_set(TASK_DONE, "Sent " .. (scan.title ~= "" and scan.title or "the spool") .. " to " .. label)
                if (station_base() or bridge_scale()) and assigned[n] then
                    t.weigh_spool, t.weigh_label = assigned[n], label
                    s_task_weigh_now:set(1)
                end
            else
                task_set(TASK_FAILED, tostring(err or "Assign failed"))
            end
        end)
    elseif mode == MODE_STATION then
        local data, err = http("POST", "/api/assign", station_body({ slot = n }))
        t.kind = "armed_done"
        if task ~= t then return end
        if not data or data.ok == false then
            task_set(TASK_FAILED, "Assign failed: " .. tostring(err or trim(data and (data.message or data.error))))
        else
            remember_assign(n, scan.spool_id)
            task_set(TASK_DONE, trim(data.message) ~= "" and data.message
                or ("Sent " .. scan.title .. " to " .. label))
            if assigned[n] then
                t.weigh_spool, t.weigh_label = assigned[n], label
                s_task_weigh_now:set(1)
            end
        end
    end
end

local function start_arm(ctx)
    local label = trim(ctx.label)
    open_task({ kind = "arm", target = slot_target(ctx), slot = slot_number(ctx), label = label },
        "Scan a spool for " .. label,
        "Hold the spool's tag to the reader. It goes to " .. label .. ".")
    if mode == MODE_PRINTER and picker_open() then close_picker() end
    local left = ARM_SECONDS
    task_timer = helix.timer.every(1000, function()
        left = left - 1
        if not task or task.kind ~= "arm" then return end
        if left <= 0 then
            end_task_timer()
            task.kind = "armed_done"
            task_set(TASK_FAILED, "No tag was scanned in " .. ARM_SECONDS .. " s")
        end
    end)
end

cancel_task = function()
    local t = task
    close_task()
    if not t then return end
    if t.kind == "write" then
        if mode == MODE_PRINTER then
            helix.gcode("NFC_WRITE_CANCEL")
        elseif mode == MODE_STATION then
            http("POST", "/api/write", { cancel = true })
        end
    end
end

helix.ui.on("task_cancel", function() cancel_task() end)

-- Overwrite: the same write again, allowed over the vendor data. The tag
-- still on the reader is written (both backends re-read it).
helix.ui.on("task_force", function()
    local t = task
    if not t or t.kind ~= "write" or not t.ctx or s_task_force:get() ~= 1 then return end
    start_write(t.ctx, true)
end)
helix.ui.on("task_close", function() close_task() end)

helix.ui.on("task_tare", function()
    if not task or task.kind ~= "weigh" then return end
    local data, err
    if task.bridge then
        data, err = scale_call({ action = "tare" })
    else
        data, err = http("POST", "/api/scale", { tare = true })
    end
    if not data then helix.ui.toast("Zero failed: " .. err, "error") end
    weigh_poll()
end)

helix.ui.on("task_send", function()
    if not task or task.kind ~= "weigh" or not task.grams then return end
    local grams = math.floor(task.grams + 0.5)
    local id = task.spool
    local res, err = helix.moonraker.call("server.spoolman.proxy", {
        request_method = "PUT",
        path = "/v1/spool/" .. id .. "/measure",
        body = { weight = grams },
    })
    if res == nil then
        task_set(TASK_FAILED, "Spoolman: " .. tostring(err))
        return
    end
    end_task_timer()
    task.kind = "weighed"
    s_task_send:set(0)
    local left = type(res) == "table" and (res.remaining_weight or (res.result or {}).remaining_weight)
    task_set(TASK_DONE, string.format("Saved %d g for spool #%d%s", grams, id,
        left and string.format(": %.0f g of filament left", left) or ""))
end)

local function has_spool(ctx) return ctx.spool_id ~= nil and tonumber(ctx.spool_id) ~= nil end
local function is_empty(ctx) return trim(ctx.material) == "" and not has_spool(ctx) end

local function read_slot(n)
    if gcode("NFC_RESCAN SLOT=" .. n) then
        helix.ui.toast("Reading the tag in slot " .. n .. " again", "info")
    end
end

-- Page buttons, one per head (the slot menu holds only 4 items per plugin).
for n = 1, 4 do
    helix.ui.on("read_slot_" .. n, function()
        if slot_reader() then read_slot(n) end
    end)
end

helix.ui.on("can_write_here", function(ctx)
    if native() or mode == MODE_NONE or is_empty(ctx) then return false end
    if slot_reader() and not (slot_write() and slot_number(ctx)) then return false end
    if mode == MODE_STATION and not has_spool(ctx) then
        return { visible = true, enabled = false, reason = "Needs a Spoolman spool" }
    end
    return true
end)

helix.ui.on("write_here", function(ctx) start_write(ctx) end)

-- The slot's spool, or for an empty slot the one this screen sent there.
local function weigh_spool(ctx)
    if has_spool(ctx) then return math.tointeger(tonumber(ctx.spool_id)) end
    local n = slot_number(ctx)
    return n and assigned[n] or nil
end

helix.ui.on("can_weigh_here", function(ctx)
    local scale = bridge_scale() or (station_base() ~= nil and station_scale == true)
    return scale and weigh_spool(ctx) ~= nil
end)

helix.ui.on("weigh_here", function(ctx)
    local id = weigh_spool(ctx)
    if id then start_weigh(id, trim(ctx.label)) end
end)

helix.ui.on("task_weigh_now", function()
    local t = task
    if not t or not t.weigh_spool then return end
    start_weigh(t.weigh_spool, t.weigh_label or "")
end)

-- Pressure advance: NFC_PA_CALIBRATE BACKGROUND=1 returns at once; the card follows
-- printer.lanetag_klipper.pressure_advance.calibration. The printer heats and moves, so ask first.
local function start_pa(head, missing, what)
    if mode ~= MODE_PRINTER or s_pa_show:get() ~= 1 then return end
    helix.ui.confirm("Measure pressure advance",
        what .. ". The printer heats each head and measures it at the purge position, nothing on the bed.",
        {
            severity = "info",
            confirm_text = "Measure",
            on_confirm = function()
                if gcode("NFC_PA_CALIBRATE HEAD=" .. head .. " MISSING=" .. missing .. " BACKGROUND=1") then
                    helix.ui.toast("Pressure advance measurement started", "info")
                end
            end,
        })
end

helix.ui.on("pa_missing", function()
    start_pa("ALL", 1, "Every head whose spool has no stored value")
end)

helix.ui.on("pa_all", function()
    start_pa("ALL", 0, "Every head with a Spoolman spool, measured again")
end)

-- One head, measured again (HelixScreen allows 4 slot menu items per plugin; these are buttons).
for n = 1, 4 do
    helix.ui.on("pa_head_" .. n, function()
        start_pa(tostring(n - 1), 0, "Head " .. n .. ", measured again")
    end)
end

helix.ui.on("can_arm_here", function(ctx)
    if native() then return false end
    if slot_reader() then
        if slot_number(ctx) then return true end
        return { visible = true, enabled = false, reason = "Use the LaneTag page" }
    end
    if mode == MODE_NONE or not is_empty(ctx) then return false end
    local ok = (mode == MODE_PRINTER) and slot_target(ctx) or slot_number(ctx)
    if not ok then return { visible = true, enabled = false, reason = "Use the LaneTag page" } end
    return true
end)

helix.ui.on("arm_here", function(ctx)
    if slot_reader() then
        local n = slot_number(ctx)
        if n then read_slot(n) end
        return
    end
    start_arm(ctx)
end)

-- The home tile ------------------------------------------------------------------

helix.widget("tile", {
    on_size = function(cols, rows, w, h)
        s_compact:set((cols < 2 and rows < 2) and 1 or 0)
        s_tall:set(rows >= 2 and 1 or 0)
    end,
})

-- Settings ---------------------------------------------------------------------------

for _, key in ipairs({ "source", "station_host", "station_password", "station_printer", "poll_seconds",
                       "own_prompt", "restore_lane_spools" }) do
    helix.settings.on_change(key, function() start() end)
end

-- A printer switch reloads every plugin; a Moonraker reconnect keeps it, so
-- look again when the connection comes back.
helix.printer.watch("connected", function(c)
    if c then start() end
end)

function on_unload()
    stop(false)
end

start()
