-- Off-device smoke test: runs lanetag/main.lua against a fake `helix` API
-- and checks what the subjects show in both modes.
--
--   lua tests/harness.lua <path to lanetag/>
--
-- Async calls of the real API (moonraker.call, http, gcode, sleep) return at
-- once here. This proves the Lua runs and maps data to subjects; it proves
-- nothing about the XML or the real API's timing.

local dir = arg[1] or "lanetag"
package.path = dir .. "/?.lua;" .. package.path

local failures = 0
local function check(cond, msg)
    if cond then
        print("ok   " .. msg)
    else
        failures = failures + 1
        print("FAIL " .. msg)
    end
end

local function json_encode(v)
    local t = type(v)
    if t == "table" then
        if #v > 0 or next(v) == nil then
            local parts = {}
            for _, x in ipairs(v) do parts[#parts + 1] = json_encode(x) end
            if #v > 0 then return "[" .. table.concat(parts, ",") .. "]" end
            return "{}"
        end
        local parts = {}
        for k, x in pairs(v) do parts[#parts + 1] = string.format("%q:%s", k, json_encode(x)) end
        table.sort(parts)
        return "{" .. table.concat(parts, ",") .. "}"
    elseif t == "string" then
        return string.format("%q", v)
    elseif v == nil then
        return "null"
    end
    return tostring(v)
end

local function new_world(opts)
    local W = {
        subjects = {}, handlers = {}, gcodes = {}, leases = {}, http_log = {}, toasts = {},
        settings = {
            source = "Auto", station_host = "", station_password = "", station_printer = 0,
            poll_seconds = 2, toast_on_scan = true, open_on_scan = true,
        },
        timers = {}, sub_fn = nil, overlays = 0,
    }
    for k, v in pairs(opts.settings or {}) do W.settings[k] = v end

    local function subject(kind)
        return function(name, init)
            local s = { v = init, observers = {} }
            function s:get() return self.v end
            function s:set(v)
                if kind == "int" then assert(math.type(v) == "integer", name .. ": int subject set to " .. tostring(v)) end
                if kind == "string" then assert(type(v) == "string", name .. ": string subject set to " .. type(v)) end
                self.v = v
            end
            function s:observe(fn) table.insert(self.observers, fn) end
            W.subjects[name] = s
            return s
        end
    end

    helix = {
        log = { debug = print, info = print, warn = print, error = print },
        subject = { int = subject("int"), string = subject("string") },
        ui = {
            on = function(name, fn) W.handlers[name] = fn end,
            toast = function(msg, sev) table.insert(W.toasts, (sev or "info") .. ": " .. msg) end,
            confirm = function(title, msg, o) W.last_confirm = { title = title, msg = msg, o = o } end,
            overlay = function(component, attrs)
                W.overlays = W.overlays + 1
                W.opened = W.opened or {}
                table.insert(W.opened, component)
                local h = { open = true, component = component }
                h.is_open = function() return h.open end
                h.close = function()
                    if h.open and attrs and attrs.on_close then attrs.on_close("plugin") end
                    h.open = false
                end
                h.user_close = function()
                    if h.open and attrs and attrs.on_close then attrs.on_close("user") end
                    h.open = false
                end
                if attrs and attrs.on_open then attrs.on_open() end
                W.last_overlay = h
                return h
            end,
            table = function(name, spec)
                local t = { rows = {}, spec = spec }
                function t:set_rows(rows) self.rows = rows end
                function t:selected() return nil end
                function t:select() return false end
                W.tables = W.tables or {}
                W.tables[name] = t
                return t
            end,
        },
        settings = {
            get = function(k) return W.settings[k] end,
            set = function(k, v) W.settings[k] = v end,
            on_change = function(k, fn) end,
        },
        printer = {
            get = function(k) if k == "connected" then return true end end,
            watch = function() end,
            -- HelixScreen 1.2: true while it drives that object itself
            native = opts.native_api ~= false and function(object)
                if type(object) ~= "string" then error("bad object") end
                return W.native == true and object == "lanetag_klipper"
            end or nil,
        },
        moonraker = {
            call = function(method, params)
                if method == "printer.objects.list" then return { objects = opts.objects or {} } end
                if method == "printer.ff_nfc.screen" or method == "printer.lanetag_klipper.screen" then
                    -- LaneTag for Klipper before 0.8.1 has no endpoint
                    if opts.no_screen_rpc then return nil, "Method not found" end
                    W.lease_method = method
                    table.insert(W.leases, params.client .. " " .. params.lease)
                    return { screen = params.lease > 0 and params.client or "" }
                end
                if opts.call then return opts.call(method, params) end
                return nil, "unexpected " .. method
            end,
            query = function(want)
                local out = {}
                for _, name in ipairs(opts.objects or {}) do
                    if want[name] then out[name] = { state = "x" } end
                end
                for name, fields in pairs(opts.status or {}) do
                    if want[name] then out[name] = fields end
                end
                out.ff_nfc_missing = {}
                -- HelixScreen 1.2 hands back the whole JSON-RPC message
                return { id = 1, jsonrpc = "2.0", result = { eventtime = 1.0, status = out } }
            end,
            subscribe = function(objects, fn)
                W.subscribed = objects
                W.sub_fn = fn
                if opts.snapshot then fn(opts.snapshot, true) end
                return { cancel = function() end }
            end,
        },
        gcode = function(script)
            table.insert(W.gcodes, script)
            return true
        end,
        http = {
            get = function(url, o) return W.http_reply("GET", url, o) end,
            post = function(url, o) return W.http_reply("POST", url, o) end,
        },
        timer = {
            every = function(ms, fn) local t = { fn = fn, cancel = function() end }; table.insert(W.timers, t); return t end,
            after = function(ms, fn)
                local t = { fn = fn, cancel = function() end }
                W.after = W.after or {}
                table.insert(W.after, t)
                return t
            end,
        },
        sleep = function() end,
        json = {
            encode = json_encode,
            decode = function(s) return opts.decode and opts.decode(s) or nil end,
        },
        widget = function(name, hooks) W.widget = hooks end,
    }
    W.http_reply = function(method, url, o)
        table.insert(W.http_log, method .. " " .. url .. (o and o.body and (" " .. o.body) or ""))
        W.last_headers = o and o.headers
        return opts.http(method, url, o)
    end
    return W
end

local function load_plugin()
    package.loaded["palette"] = nil
    local chunk = assert(loadfile(dir .. "/main.lua"))
    chunk()
end

local function S(W, name) return W.subjects[name]:get() end

-- 1. Printer mode, T1-like: flsun_nfc object, a reader, no scan yet.
do
    print("-- printer mode")
    local W = new_world({
        objects = { "lane_tags ff_nfc", "flsun_nfc", "extruder" },
        snapshot = {
            ["lane_tags ff_nfc"] = { version = "0.7.0", tags = { pending = nil } },
            flsun_nfc = { enabled = true, reader = "PN532 v1.6 on /dev/ttyUSB1", state = "connected",
                          error = "", pending = false, qr_scanning = false, last = nil },
        },
    })
    load_plugin()
    check(S(W, "mode") == 1, "printer mode picked")
    check(W.subscribed and W.subscribed.flsun_nfc ~= nil, "subscribed to flsun_nfc")
    check(S(W, "source") == "LaneTag for Klipper 0.7.0", "source line: " .. S(W, "source"))
    check(S(W, "reader_ok") == 1, "reader ok")
    check(S(W, "has_last") == 0, "no scan yet")
    check(#W.toasts == 0, "no toast at start")

    -- a scan arrives
    W.sub_fn({ flsun_nfc = { last = { uid = "04A1B2", title = "Sunlu PLA+ Red", material = "PLA+",
                                    color = "D4181C", spool_id = 36, time = 1000.5 } } }, false)
    check(S(W, "has_last") == 1, "scan shown")
    check(S(W, "title") == "Sunlu PLA+ Red", "title")
    check(S(W, "detail"):find("PLA%+") and S(W, "detail"):find("Spoolman #36"), "detail: " .. S(W, "detail"))
    check(S(W, "color_idx") > 0, "color mapped to swatch " .. S(W, "color_idx"))
    check(#W.toasts == 1, "toast on new scan")
    check(S(W, "can_spool") == 0, "spool known: no create button")

    -- waiting for a slot; the slot menu offers it
    W.sub_fn({ flsun_nfc = { pending = true } }, false)
    check(S(W, "waiting") == 1, "waiting for slot")
    local ok = W.handlers.can_assign_here({ unit = 0, slot = 0, label = "Extruder" })
    check(ok == true, "slot menu item enabled")
    W.handlers.assign_here({ unit = 0, slot = 0, label = "Extruder" })
    check(W.gcodes[#W.gcodes] == "NFC_ASSIGN SLOT=1", "assign gcode: " .. tostring(W.gcodes[#W.gcodes]))
    W.handlers.assign_here({ unit = 1, slot = 2, label = "lane7" })
    check(W.gcodes[#W.gcodes] == "NFC_ASSIGN LANE=lane7", "lane assign gcode")
    -- AFC: second unit, HelixScreen's label carries the global lane number
    check(W.handlers.can_assign_here({ unit = 1, slot = 0, label = "Lane 5" }) == true, "second unit enabled")
    W.handlers.assign_here({ unit = 1, slot = 0, label = "Lane 5" })
    check(W.gcodes[#W.gcodes] == "NFC_ASSIGN SLOT=5", "global lane number: " .. tostring(W.gcodes[#W.gcodes]))
    -- not waiting: the last tag is made to wait again first
    W.sub_fn({ flsun_nfc = { pending = false } }, false)
    check(W.handlers.can_assign_here({ unit = 0, slot = 1, label = "Lane 2" }) == true, "offered without a waiting scan")
    W.handlers.assign_here({ unit = 0, slot = 1, label = "Lane 2" })
    check(W.gcodes[#W.gcodes] == "NFC_PROMPT\nNFC_ASSIGN SLOT=2", "prompt then assign")
    W.sub_fn({ flsun_nfc = { pending = true } }, false)

    -- other actions
    W.handlers.rescan()
    check(W.gcodes[#W.gcodes] == "NFC_RESCAN", "rescan")
    W.handlers.toggle_enabled()
    check(W.gcodes[#W.gcodes] == "NFC_DISABLE", "disable")
    W.handlers.pick_slot()
    check(W.gcodes[#W.gcodes] == "NFC_PROMPT", "prompt")

    -- unknown tag: create spool offered
    W.sub_fn({ flsun_nfc = { pending = false, last = { uid = "0499", title = "PETG", material = "PETG",
                                                     color = "00FF00", time = 1002 } } }, false)
    check(S(W, "can_spool") == 1, "unknown spool: create button")
    check(S(W, "status") == "Not in Spoolman", "status: " .. S(W, "status"))
    check(W.overlays == 0, "old lanetag-klipper (no screen field): no picker")
end

-- 1b. Printer mode with LaneTag for Klipper 0.8+: the screen lease and the
--     lane picker in place of the web prompt.
do
    print("-- printer mode, lane picker")
    local W = new_world({
        objects = { "lane_tags ff_nfc", "ff_nfc" },
        snapshot = {
            ["lane_tags ff_nfc"] = { version = "0.8.0" },
            ff_nfc = { enabled = true, reader = "PN532", state = "connected", error = "",
                       pending = false, qr_scanning = false, last = nil, screen = "" },
        },
    })
    load_plugin()
    check(W.after and #W.after == 1, "lease claim queued")
    W.after[1].fn()
    check(W.leases[#W.leases] == "helixscreen 300", "claim: " .. tostring(W.leases[#W.leases]))
    check(#W.gcodes == 0, "claim sends no G-code")
    check(#W.timers == 1, "lease renew timer")
    W.sub_fn({ ff_nfc = { screen = "helixscreen" } }, false)
    check(#W.after == 1, "no second claim once held")

    -- a scan waits: the picker opens with the lanes
    W.sub_fn({ ff_nfc = {
        pending = true,
        last = { uid = "04AA", title = "Sunlu PLA Red", material = "PLA", color = "D4181C", time = 5 },
        choices = { hint = "Choose the AFC lane", create_spool = true, slots = {
            { slot = 1, label = "lane1", material = "PLA", color = "FFFFFF", loaded = true },
            { slot = 2, label = "lane2", material = "", color = "", loaded = false },
            { slot = 3, label = "lane3", material = "PETG", color = "2050D0", loaded = true },
            { slot = 4, label = "lane4", material = "", color = "", loaded = false } } } } }, false)
    check(W.opened and W.opened[#W.opened] == "lanetag__picker", "picker opened")
    check(S(W, "pick_hint") == "Choose the AFC lane", "hint")
    check(S(W, "pick_spool") == 1, "add to Spoolman offered")
    check(S(W, "l1_show") == 1 and S(W, "l4_show") == 1 and S(W, "l5_show") == 0, "four cards")
    check(S(W, "l1_label") == "lane1" and S(W, "l1_info") == "PLA" and S(W, "l1_empty") == 0, "card 1")
    check(S(W, "l2_empty") == 1 and S(W, "l2_info") == "" and S(W, "l2_color") == 0, "card 2 empty")
    check(S(W, "l3_color") > 0, "card 3 color")
    local before = W.overlays
    W.sub_fn({ ff_nfc = { pending = true } }, false)
    check(W.overlays == before, "picker not opened twice")

    W.handlers.lane("2")
    check(W.gcodes[#W.gcodes] == "NFC_ASSIGN SLOT=2", "lane tap: " .. tostring(W.gcodes[#W.gcodes]))
    check(not W.last_overlay.is_open(), "picker closed on tap")
    W.sub_fn({ ff_nfc = { pending = false } }, false)

    -- backing out cancels the scan
    W.sub_fn({ ff_nfc = { pending = true } }, false)
    check(W.last_overlay.is_open(), "picker open again")
    W.last_overlay.user_close()
    check(W.gcodes[#W.gcodes] == "NFC_CANCEL", "back = cancel")
    -- the scan leaves pending elsewhere (web, timeout): picker closes
    W.sub_fn({ ff_nfc = { pending = true } }, false)
    local n = #W.gcodes
    W.sub_fn({ ff_nfc = { pending = false } }, false)
    check(not W.last_overlay.is_open() and #W.gcodes == n, "closed without a cancel")

    -- Pick a slot on the page asks lanetag-klipper to make the tag wait
    W.handlers.pick_slot()
    check(W.gcodes[#W.gcodes] == "NFC_PROMPT", "pick slot: NFC_PROMPT")

    -- Klipper restarted: the lease is gone, claim again
    W.sub_fn({ ff_nfc = { screen = "" } }, false)
    check(#W.after == 2, "re-claim after restart")

    -- pressure advance card and slot menu
    check(S(W, "pa_show") == 0, "no PA card without NFC_PA_CALIBRATE")
    W.sub_fn({ ff_nfc = { pressure_advance = { calibrate = true,
                                               calibration = { running = false, message = "" } } } }, false)
    check(S(W, "pa_show") == 1, "PA card shown")
    W.handlers.pa_head_2()
    check(W.last_confirm and W.last_confirm.title == "Measure pressure advance", "PA asks first")
    W.last_confirm.o.on_confirm()
    check(W.gcodes[#W.gcodes] == "NFC_PA_CALIBRATE HEAD=1 MISSING=0 BACKGROUND=1",
          "PA one head: " .. tostring(W.gcodes[#W.gcodes]))
    W.handlers.pa_missing()
    W.last_confirm.o.on_confirm()
    check(W.gcodes[#W.gcodes] == "NFC_PA_CALIBRATE HEAD=ALL MISSING=1 BACKGROUND=1", "PA missing")
    W.sub_fn({ ff_nfc = { pressure_advance = { calibrate = true,
                                               calibration = { running = true, message = "PA T1: measuring spool 7" } } } },
             false)
    check(S(W, "pa_running") == 1 and S(W, "pa_line") == "PA T1: measuring spool 7", "PA progress shown")
end

-- 1b2. The snapshot came before Klipper was ready (no fields): the plugin
--      asks for the screen field once.
do
    print("-- printer mode, early snapshot")
    local W = new_world({
        objects = { "lane_tags ff_nfc", "ff_nfc" },
        snapshot = { ["lane_tags ff_nfc"] = {}, ff_nfc = {} },
    })
    load_plugin()
    W.sub_fn({ ff_nfc = { state = "connected" } }, false)
    check(W.after and #W.after == 1, "probe queued")
    helix.moonraker.query = function(want)
        return { result = { status = { ff_nfc = { screen = "", pending = false } } } }
    end
    W.after[1].fn()
    check(#W.after == 2, "probe found the field, claim queued")
    W.after[2].fn()
    check(W.leases[#W.leases] == "helixscreen 300", "claimed after probe")
end

-- 1b3. LaneTag for Klipper 0.8.0 has no printer.ff_nfc.screen: NFC_SCREEN.
do
    print("-- printer mode, lease by G-code")
    local W = new_world({
        objects = { "lane_tags ff_nfc", "ff_nfc" },
        no_screen_rpc = true,
        snapshot = {
            ["lane_tags ff_nfc"] = { version = "0.8.0" },
            ff_nfc = { enabled = true, reader = "PN532", state = "connected", error = "",
                       pending = false, qr_scanning = false, last = nil, screen = "" },
        },
    })
    load_plugin()
    W.after[1].fn()
    check(W.gcodes[#W.gcodes] == "NFC_SCREEN CLIENT=helixscreen LEASE=300", "fallback claim: " .. tostring(W.gcodes[#W.gcodes]))
    check(#W.leases == 0, "no endpoint lease")
end

-- 1c. own_prompt off: no lease, no picker
do
    print("-- printer mode, own_prompt off")
    local W = new_world({
        objects = { "lane_tags ff_nfc", "ff_nfc" },
        settings = { own_prompt = false },
        snapshot = { ["lane_tags ff_nfc"] = { version = "0.8.0" },
                     ff_nfc = { state = "connected", pending = false, screen = "" } },
    })
    load_plugin()
    check(W.after == nil and #W.timers == 0, "no claim")
    W.sub_fn({ ff_nfc = { pending = true, last = { uid = "1", title = "x", time = 1 },
                          choices = { slots = { { slot = 1, label = "lane1", loaded = false } } } } }, false)
    check(W.overlays == 0, "no picker (web prompt)")
end

-- 1c2. QR scan with the lease held: no web prompt, so a failed scan is a toast.
do
    print("-- printer mode, QR scan fails")
    local W = new_world({
        objects = { "lane_tags ff_nfc", "ff_nfc" },
        snapshot = { ["lane_tags ff_nfc"] = { version = "0.8.0" },
                     ff_nfc = { state = "connected", pending = false, screen = "helixscreen",
                                qr_scanning = false, qr_error = "" } },
    })
    load_plugin()
    W.sub_fn({ ff_nfc = { qr_scanning = true } }, false)
    check(#W.toasts == 0, "no toast while scanning")
    W.sub_fn({ ff_nfc = { qr_scanning = false, qr_error = "No QR code found" } }, false)
    check(W.toasts[#W.toasts] == "error: QR label: No QR code found", "toast on failed QR scan")
    W.sub_fn({ ff_nfc = { state = "connected" } }, false)
    check(#W.toasts == 1, "toast once")
end

-- 1d. Slot menu: write a tag, scan a spool for an empty slot.
do
    print("-- printer mode, write tag + scan for slot")
    local W = new_world({
        objects = { "lane_tags ff_nfc", "ff_nfc" },
        snapshot = { ["lane_tags ff_nfc"] = { version = "0.8.0" },
                     ff_nfc = { state = "connected", pending = false, screen = "helixscreen",
                                write = { state = "done", message = "Wrote OpenSpool" } } },
    })
    load_plugin()
    check(W.subscribed.ff_nfc[11] == "write", "subscribed to write")
    local loaded = { unit = 0, slot = 2, label = "Lane 3", spool_id = 36, material = "PLA" }
    check(W.handlers.can_write_here(loaded) == true, "write offered")
    check(W.handlers.can_write_here({ unit = 0, slot = 3, label = "Lane 4" }) == false, "no write on empty slot")
    W.handlers.write_here(loaded)
    check(W.gcodes[#W.gcodes] == "NFC_WRITE SPOOL=36 FORMAT=openspool", "write gcode: " .. W.gcodes[#W.gcodes])
    check(W.opened[#W.opened] == "lanetag__task", "task overlay")
    -- an earlier write's "done" is not this one
    W.sub_fn({ ff_nfc = { write = { state = "done", message = "Wrote OpenSpool" } } }, false)
    check(S(W, "task_state") == 0, "old done ignored")
    W.sub_fn({ ff_nfc = { write = { state = "waiting", message = "Hold a tag to the reader" } } }, false)
    check(S(W, "task_msg") == "Hold a tag to the reader", "waiting message")
    W.sub_fn({ ff_nfc = { write = { state = "waiting", message = "This tag holds Bambu data. Hold another tag to the reader." } } }, false)
    check(S(W, "task_state") == 0 and S(W, "task_msg"):find("Bambu"), "refused tag shown")
    check(S(W, "task_force") == 0, "no Overwrite without force support")
    -- a vendor tag a forced write may replace: Overwrite writes again with FORCE=1
    W.sub_fn({ ff_nfc = { write = { state = "waiting", message = "This tag holds Elegoo data; only blank,"
        .. " OpenSpool and OpenPrintTag tags are overwritten. Write with FORCE=1 to replace it (the Elegoo"
        .. " data is lost). Hold another tag to the reader." } } }, false)
    check(S(W, "task_force") == 1, "Overwrite offered")
    check(S(W, "task_msg"):find("Tap Overwrite") and not S(W, "task_msg"):find("FORCE"), "overwrite msg: " .. S(W, "task_msg"))
    W.handlers.task_force()
    check(W.gcodes[#W.gcodes] == "NFC_WRITE SPOOL=36 FORMAT=openspool FORCE=1", "forced gcode: " .. W.gcodes[#W.gcodes])
    check(S(W, "task_force") == 0, "Overwrite hidden while forcing")
    W.sub_fn({ ff_nfc = { write = { state = "waiting", message = "This tag holds Elegoo data; Write with FORCE=1" } } }, false)
    check(S(W, "task_force") == 0, "no second Overwrite on a forced write")
    W.sub_fn({ ff_nfc = { write = { state = "done", message = "Wrote OpenSpool over the tag's Elegoo data" } } }, false)
    check(S(W, "task_state") == 1, "done")
    W.handlers.task_close()
    check(not W.last_overlay.is_open(), "closed")

    -- no spool: material, color and brand
    W.settings.tag_format = "OpenPrintTag"
    W.handlers.write_here({ unit = 0, slot = 1, label = "Lane 2", material = "PLA+", color = "#D4181C",
                            brand = "Sunlu Pro" })
    check(W.gcodes[#W.gcodes] == 'NFC_WRITE MATERIAL=PLA+ COLOR=D4181C BRAND="Sunlu Pro" FORMAT=auto',
        "material write: " .. W.gcodes[#W.gcodes])
    W.handlers.task_cancel()
    check(W.gcodes[#W.gcodes] == "NFC_WRITE_CANCEL", "cancel write")

    -- scan for an empty slot
    local empty = { unit = 0, slot = 3, label = "Lane 4" }
    check(W.handlers.can_arm_here(empty) == true, "scan-for-slot on empty slot")
    check(W.handlers.can_arm_here(loaded) == false, "not on a loaded slot")
    W.handlers.arm_here(empty)
    check(W.opened[#W.opened] == "lanetag__task" and S(W, "task_state") == 0, "waiting for a scan")
    local before = W.overlays
    local n_after = #(W.after or {})
    W.sub_fn({ ff_nfc = { pending = true,
        last = { uid = "04CC", title = "Elegoo PLA Blue", material = "PLA", color = "2050D0", time = 9 },
        choices = { slots = { { slot = 4, label = "Lane 4", loaded = false } } } } }, false)
    check(W.overlays == before, "no picker for an armed slot")
    check(#W.after == n_after + 1, "assign queued")
    W.after[#W.after].fn()
    check(W.gcodes[#W.gcodes] == "NFC_ASSIGN SLOT=4", "armed assign: " .. W.gcodes[#W.gcodes])
    check(S(W, "task_state") == 1, "armed done")
    check(S(W, "task_weigh_now") == 0, "no weigh offer without a station")
end

-- 1e. Weigh a spool just sent to an empty slot (not loaded yet).
do
    print("-- printer mode + station scale: weigh after assign")
    local status = { reader = { ok = true },
        scale = { enabled = true, state = "connected", grams = 1100, settled = true, can_tare = true, calibrated = true } }
    local W = new_world({
        objects = { "lane_tags ff_nfc", "ff_nfc" },
        settings = { station_host = "10.0.1.197" },
        snapshot = { ["lane_tags ff_nfc"] = { version = "0.8.0" },
                     ff_nfc = { state = "connected", pending = false, screen = "helixscreen" } },
        http = function() return { status = 200, body = "status" } end,
        decode = function() return status end,
    })
    load_plugin()
    local empty = { unit = 0, slot = 3, label = "Lane 4" }
    check(W.handlers.can_weigh_here(empty) == false, "empty slot, nothing sent: no weigh")
    -- picker tap
    W.sub_fn({ ff_nfc = { pending = true,
        last = { uid = "04DD", title = "SUNLU PLA+ Green", material = "PLA+", color = "05AA3D", spool_id = 53, time = 3 },
        choices = { slots = { { slot = 4, label = "Lane 4", loaded = false } } } } }, false)
    W.handlers.lane("1")
    check(W.gcodes[#W.gcodes] == "NFC_ASSIGN SLOT=4", "picker assign")
    check(W.handlers.can_weigh_here(empty) == true, "weigh offered on the empty slot")
    W.handlers.weigh_here(empty)
    check(S(W, "task_title") == "Weigh spool #53 (Lane 4)", "weigh title: " .. S(W, "task_title"))
    W.handlers.task_close()

    -- scan-for-slot: Weigh on scale offered when it is done
    local empty3 = { unit = 0, slot = 2, label = "Lane 3" }
    W.handlers.arm_here(empty3)
    W.sub_fn({ ff_nfc = { pending = true,
        last = { uid = "04EE", title = "Elegoo PLA", material = "PLA", color = "FFFFFF", spool_id = 60, time = 4 } } }, false)
    W.after[#W.after].fn()
    check(S(W, "task_weigh_now") == 1, "weigh offered after the assign")
    W.handlers.task_weigh_now()
    check(S(W, "task_title") == "Weigh spool #60 (Lane 3)" and S(W, "task_weigh") == 1, "weigh started")
end

-- 1f. A station without a scale: no Weigh on scale.
do
    print("-- printer mode + station without a scale")
    local W = new_world({
        objects = { "lane_tags ff_nfc", "ff_nfc" },
        settings = { station_host = "10.0.1.197" },
        snapshot = { ["lane_tags ff_nfc"] = { version = "0.8.0" },
                     ff_nfc = { state = "connected", pending = false, screen = "helixscreen" } },
        http = function() return { status = 200, body = "status" } end,
        decode = function() return { reader = { ok = true }, scale = { enabled = false } } end,
    })
    load_plugin()
    check(W.handlers.can_weigh_here({ unit = 0, slot = 0, label = "Lane 1", spool_id = 52 }) == false,
        "no scale: weigh hidden")
end

-- 1g. Slot readers (Snapmaker U1): no Write tag; Scan for this slot reads that slot again.
do
    print("-- printer mode, slot readers")
    local W = new_world({
        objects = { "lane_tags ff_nfc", "ff_nfc" },
        snapshot = { ["lane_tags ff_nfc"] = { version = "0.8.0" },
                     ff_nfc = { state = "connected", pending = false, screen = "helixscreen", slot_reader = true } },
    })
    load_plugin()
    check(W.handlers.can_write_here({ unit = 0, slot = 0, label = "Lane 1", spool_id = 52, material = "PLA" }) == false,
        "slot reader: write hidden")
    check(W.handlers.can_arm_here({ unit = 0, slot = 1, label = "Lane 2" }) == true,
        "slot reader: scan-for-slot shown on an empty slot")
    check(W.handlers.can_arm_here({ unit = 0, slot = 2, label = "Lane 3", spool_id = 6, material = "PLA" }) == true,
        "slot reader: scan-for-slot shown on a loaded slot")
    W.handlers.arm_here({ unit = 0, slot = 2, label = "Lane 3", spool_id = 6, material = "PLA" })
    check(W.gcodes[#W.gcodes] == "NFC_RESCAN SLOT=3", "slot reader: scan-for-slot reads that slot again")
    W.handlers.read_slot_2()
    check(W.gcodes[#W.gcodes] == "NFC_RESCAN SLOT=2", "slot reader: page button reads slot 2 again")
end

-- 1h. Slot readers that write (lanetag-klipper slot_write): Write tag writes the slot's tag.
do
    print("-- printer mode, slot readers that write")
    local W = new_world({
        objects = { "lane_tags ff_nfc", "ff_nfc" },
        snapshot = { ["lane_tags ff_nfc"] = { version = "0.15.0" },
                     ff_nfc = { state = "connected", pending = false, screen = "helixscreen", slot_reader = true,
                                slot_write = true } },
    })
    load_plugin()
    check(W.subscribed.ff_nfc[14] == "slot_write", "subscribed to slot_write")
    local head = { unit = 0, slot = 2, label = "Toolhead 3", spool_id = 6, material = "PLA" }
    check(W.handlers.can_write_here(head) == true, "slot write: write offered on a loaded slot")
    check(W.handlers.can_write_here({ unit = 0, slot = 1, label = "Toolhead 2" }) == false,
        "slot write: no write on an empty slot")
    W.handlers.write_here(head)
    check(W.gcodes[#W.gcodes] == "NFC_WRITE SPOOL=6 FORMAT=openspool SLOT=3", "slot write gcode: " .. W.gcodes[#W.gcodes])
    W.sub_fn({ ff_nfc = { write = { state = "waiting", slot = 3, message = "Writing the tag at toolhead 3" } } }, false)
    check(S(W, "task_msg") == "Writing the tag at toolhead 3", "slot write msg: " .. S(W, "task_msg"))
    -- a vendor tag ends a slot write; Overwrite still writes it with FORCE=1
    W.sub_fn({ ff_nfc = { write = { state = "failed", slot = 3, message = "This tag holds Elegoo data;"
        .. " Write with FORCE=1 to replace it." } } }, false)
    check(S(W, "task_force") == 1, "slot write: Overwrite offered after the refusal")
    check(S(W, "task_msg"):find("Tap Overwrite") and not S(W, "task_msg"):find("another tag"),
        "slot write overwrite msg: " .. S(W, "task_msg"))
    W.handlers.task_force()
    check(W.gcodes[#W.gcodes] == "NFC_WRITE SPOOL=6 FORMAT=openspool FORCE=1 SLOT=3",
        "slot write forced: " .. W.gcodes[#W.gcodes])
    W.sub_fn({ ff_nfc = { write = { state = "waiting", slot = 3, message = "Writing the tag at toolhead 3" } } }, false)
    W.sub_fn({ ff_nfc = { write = { state = "done", slot = 3, message = "Wrote OpenSpool over the tag's Elegoo data" } } }, false)
    check(S(W, "task_state") == 1, "slot write done")
end

-- 2. Station mode: no lanetag-klipper, address set.
do
    print("-- station mode")
    local status = {
        device = "lanetag-ab12", version = "v0.4.0", ip = "10.0.1.197", active = 0,
        printers = { { name = "AD5X-1" } },
        reader = { ok = true, name = "PN532 v1.6" },
        scale = { enabled = true, state = "connected", grams = 812.4, settled = true, can_tare = true, calibrated = true },
        scan = { id = 7, uid = "04AA", waiting = true, status = "Pick a slot",
                 filament = { title = "Elegoo PLA Blue", material = "PLA", color = "2050D0" } },
    }
    local slots = { ok = true, slots = { { slot = 1, label = "Slot 1", material = "PLA", color = "FF0000", loaded = true },
                                         { slot = 2, label = "Slot 2", material = "", color = "", loaded = false } } }
    local W = new_world({
        objects = { "extruder" },
        settings = { station_host = "10.0.1.197", station_password = "pw" },
        http = function(method, url)
            if url:find("/api/status") then return { status = 200, body = "status" } end
            if url:find("/api/slots") then return { status = 200, body = "slots" } end
            return { status = 200, body = "ok" }
        end,
        decode = function(s)
            if s == "status" then return status end
            if s == "slots" then return slots end
            return { ok = true, message = "Sent" }
        end,
    })
    load_plugin()
    check(S(W, "mode") == 2, "station mode picked")
    check(W.http_log[1] == "GET http://10.0.1.197/api/status", "first poll: " .. tostring(W.http_log[1]))
    check(W.last_headers and W.last_headers.Authorization == "Basic YWRtaW46cHc=", "basic auth header")
    check(S(W, "source"):find("Station Wi%-Fi v0.4.0") ~= nil, "source: " .. S(W, "source"))
    check(S(W, "title") == "Elegoo PLA Blue", "title from station")
    check(S(W, "waiting") == 1, "waiting")
    check(S(W, "scale_on") == 1 and S(W, "scale"):find("812 g") ~= nil, "scale: " .. S(W, "scale"))
    check(#W.toasts == 0, "no toast on first poll")

    -- a new scan on the next poll opens the page and loads slots
    status.scan = { id = 8, uid = "04BB", waiting = true, status = "Pick a slot",
                    filament = { title = "Sunlu PETG", material = "PETG", color = "F5F5F5" } }
    W.timers[1].fn()
    check(#W.toasts == 0, "no toast: the picker opens instead")
    check(W.overlays == 1 and W.opened[1] == "lanetag__picker", "picker opened when waiting")
    check(S(W, "l1_show") == 1 and S(W, "l2_show") == 1 and S(W, "l3_show") == 0, "picker filled")
    check(S(W, "l2_empty") == 1 and S(W, "pick_spool") == 0, "slot 2 empty, no Spoolman button")
    W.handlers.lane("2")
    local assign
    for _, l in ipairs(W.http_log) do if l:find("/api/assign") then assign = l end end
    check(assign == 'POST http://10.0.1.197/api/assign {"slot":2}', "assign POST: " .. tostring(assign))

    W.handlers.tare()
    check(W.http_log[#W.http_log] == 'POST http://10.0.1.197/api/scale {"tare":true}', "tare POST")
    W.handlers.assign_here({ unit = 0, slot = 0, label = "T0" })
    check(W.http_log[#W.http_log] == 'POST http://10.0.1.197/api/assign {"slot":1}', "slot-menu assign POST")
end

-- 2b. Station mode: weigh and write from the slot menu.
do
    print("-- station mode, weigh + write")
    local status = {
        device = "lanetag-ab12", version = "v0.4.0", ip = "10.0.1.197", active = 0,
        printers = { { name = "AD5X-1" } }, reader = { ok = true, name = "PN532" },
        scale = { enabled = true, state = "connected", grams = 1230.6, settled = false, can_tare = true, calibrated = true },
    }
    local W = new_world({
        objects = { "extruder" },
        settings = { station_host = "10.0.1.197" },
        http = function(method, url)
            if url:find("/api/status") then return { status = 200, body = "status" } end
            return { status = 200, body = "ok" }
        end,
        decode = function(s)
            if s == "status" then return status end
            return { ok = true }
        end,
    })
    load_plugin()
    local slot = { unit = 0, slot = 0, label = "Slot 1", spool_id = 12, material = "PLA" }
    check(W.handlers.can_weigh_here(slot) == true, "weigh offered")
    check(W.handlers.can_weigh_here({ unit = 0, slot = 0, label = "Slot 1", material = "PLA" }) == false,
        "no weigh without a spool")
    W.handlers.weigh_here(slot)
    check(S(W, "task_weigh") == 1 and S(W, "task_grams") == "1231 g ...", "grams: " .. S(W, "task_grams"))
    check(S(W, "task_send") == 0, "not settled: no save")
    status.scale.settled = true
    W.timers[#W.timers].fn()
    check(S(W, "task_send") == 1, "settled: save")
    local called
    helix.moonraker.call = function(method, params)
        called = { method = method, params = params }
        return { id = 12, remaining_weight = 870.4 }
    end
    W.handlers.task_send()
    check(called and called.method == "server.spoolman.proxy" and called.params.request_method == "PUT"
        and called.params.path == "/v1/spool/12/measure" and called.params.body.weight == 1231, "measure PUT")
    check(S(W, "task_state") == 1 and S(W, "task_msg"):find("870 g"), "saved: " .. S(W, "task_msg"))
    W.handlers.task_close()

    W.handlers.write_here(slot)
    check(W.http_log[#W.http_log - 1] == 'POST http://10.0.1.197/api/write {"format":"openspool","spool":12}'
        or W.http_log[#W.http_log] == 'POST http://10.0.1.197/api/write {"format":"openspool","spool":12}',
        "station write POST")
    status.write = { state = "waiting", message = "This tag holds Elegoo data; LaneTag only overwrites blank,"
        .. " OpenSpool and OpenPrintTag tags. Set Vendor tags to Overwrite to replace it (the Elegoo data is"
        .. " lost). Hold another tag to the reader." }
    W.timers[1].fn()
    check(S(W, "task_force") == 1, "station: Overwrite offered")
    W.handlers.task_force()
    check(W.http_log[#W.http_log - 1] == 'POST http://10.0.1.197/api/write {"force":true,"format":"openspool","spool":12}'
        or W.http_log[#W.http_log] == 'POST http://10.0.1.197/api/write {"force":true,"format":"openspool","spool":12}',
        "station forced write POST: " .. W.http_log[#W.http_log])
    status.write = { state = "done", message = "Wrote OpenSpool" }
    W.timers[1].fn()
    check(S(W, "task_state") == 1, "station write done")
    check(W.handlers.can_write_here({ unit = 0, slot = 0, label = "Slot 1", material = "PLA" }) ~= true,
        "station write needs a spool")
end

-- 2c. Z-Mod lane spool restore: HelixScreen dropped the spools of slots that
-- read empty for a moment after a reboot; Z-Mod still names them.
do
    print("-- Z-Mod lane spool restore")
    local status = {
        webhooks = { state = "ready" },
        zmod_color = { total_tools = 4, slots = {
            { ID = "1", hasFilament = true }, { ID = "2", hasFilament = true },
            { ID = "3", hasFilament = false }, { ID = "4", hasFilament = true } } },
        save_variables = { variables = {
            afc_spool_lane1 = 102, afc_spool_lane2 = 91, afc_spool_lane3 = 90, afc_spool_lane4 = 0 } },
    }
    local db = {
        T0 = { lane = "0", spool_id = 102, material = "PLA" },
        T1 = { lane = "1", material = "PLA" },            -- dropped while it holds filament
        T2 = { lane = "2", material = "PLA" },            -- really empty: Z-Mod drops it in 30 s
        T3 = { lane = "3", material = "PLA" },            -- Z-Mod has no spool for it
    }
    local posts = {}
    local W = new_world({
        objects = { "lane_tags ff_nfc", "ff_nfc", "zmod_color" },
        status = status,
        snapshot = { ["lane_tags ff_nfc"] = { version = "0.8.2" },
                     ff_nfc = { enabled = true, state = "connected", reader = "x" } },
        call = function(method, params)
            if method == "server.database.get_item" then
                return { result = { namespace = "lane_data", value = db } }
            elseif method == "server.database.post_item" then
                posts[#posts + 1] = params
                db[params.key] = params.value
                return { result = { namespace = "lane_data", key = params.key, value = params.value } }
            end
            return nil, "unexpected " .. method
        end,
    })
    load_plugin()
    check(#posts == 1 and posts[1].key == "T1" and posts[1].value.spool_id == 91
        and posts[1].value.material == "PLA", "lane 1 gets spool 91 back, record kept")
    check(db.T2.spool_id == nil and db.T3.spool_id == nil, "empty slot and slot without a Z-Mod spool left alone")
    local restore = W.timers[#W.timers]
    restore.fn()
    check(#posts == 1, "no second write once restored")

    db.T0.spool_id = nil
    status.webhooks.state = "startup"
    restore.fn()
    check(#posts == 1, "nothing while Klipper is not ready")
    status.webhooks.state = "ready"
    restore.fn()
    check(#posts == 2 and posts[2].key == "T0" and posts[2].value.spool_id == 102, "loaded lane restored too")

    W.settings.restore_lane_spools = false
    db.T1.spool_id = nil
    load_plugin()
    check(#posts == 2, "setting off: no restore")
end

-- 2d. Not Z-Mod: no restore timer, no lane_data reads.
do
    print("-- no restore without zmod_color")
    local calls = {}
    local W = new_world({
        objects = { "lane_tags ff_nfc", "ff_nfc" },
        snapshot = { ["lane_tags ff_nfc"] = { version = "0.8.2" }, ff_nfc = { state = "connected" } },
        call = function(method) calls[#calls + 1] = method; return nil, "x" end,
    })
    load_plugin()
    local db_calls = 0
    for _, m in ipairs(calls) do if m:find("database", 1, true) then db_calls = db_calls + 1 end end
    check(db_calls == 0, "no lane_data access")
end

-- 2e. LaneTag for Klipper 0.12+: the objects are named lanetag_klipper (and
-- the object also answers as ff_nfc, which must not win).
do
    print("-- v0.12 names")
    local W = new_world({
        objects = { "lane_tags lanetag_klipper", "lanetag_klipper", "ff_nfc" },
        snapshot = {
            ["lane_tags lanetag_klipper"] = { version = "0.12.0" },
            lanetag_klipper = { enabled = true, reader = "PN532", state = "connected", error = "",
                                pending = false, qr_scanning = false, last = nil, screen = "" },
        },
    })
    load_plugin()
    check(S(W, "mode") == 1, "printer mode picked")
    check(W.subscribed and W.subscribed.lanetag_klipper ~= nil, "subscribed to lanetag_klipper")
    check(W.subscribed and W.subscribed["lane_tags lanetag_klipper"] ~= nil,
          "subscribed to lane_tags lanetag_klipper")
    check(S(W, "source") == "LaneTag for Klipper 0.12.0", "source line: " .. S(W, "source"))
    check(S(W, "reader_ok") == 1, "reader ok")
    W.after[1].fn()
    check(W.lease_method == "printer.lanetag_klipper.screen", "lease via " .. tostring(W.lease_method))
end

-- 2b. HelixScreen 1.2 drives LaneTag for Klipper itself: no lease, no picker,
--     no Send/Scan/Write slot items; the tile, page and weighing stay.
do
    print("-- native HelixScreen")
    local W = new_world({
        objects = { "lane_tags lanetag_klipper", "lanetag_klipper" },
        snapshot = {
            ["lane_tags lanetag_klipper"] = { version = "0.14.0", contract = "1.0" },
            lanetag_klipper = { contract = "1.0", enabled = true, reader = "PN532", state = "connected",
                                error = "", pending = false, qr_scanning = false, last = nil,
                                screen = "helixscreen-native" },
        },
    })
    W.native = true
    load_plugin()
    check(S(W, "mode") == 1, "printer mode still picked")
    check(W.after == nil or #W.after == 0, "no lease claim queued")
    check(#W.timers == 0, "no lease renew timer")
    W.sub_fn({ lanetag_klipper = {
        pending = true,
        last = { uid = "04AA", title = "Sunlu PLA Red", material = "PLA", color = "D4181C", time = 5 },
        choices = { hint = "Choose", create_spool = false, slots = {
            { slot = 1, label = "Slot 1", lane = "lane1", material = "PLA", color = "FFFFFF", loaded = true },
            { slot = 2, label = "Slot 2", lane = "lane2", material = "", color = "", loaded = false } } } } },
        false)
    check(W.opened == nil or #W.opened == 0, "no picker of our own")
    check(S(W, "has_last") == 1, "the tile still shows the scan")
    local empty = { unit = 0, slot = 1, label = "Slot 2" }
    local loaded = { unit = 0, slot = 0, label = "Slot 1", material = "PLA", spool_id = 5 }
    check(W.handlers.can_assign_here(loaded) == false, "no Send last tag here")
    check(W.handlers.can_arm_here(empty) == false, "no Scan a spool for this slot")
    check(W.handlers.can_write_here(loaded) == false, "no Write tag")
    check(#W.leases == 0, "never leased")
end

-- 2c. A lease taken before HelixScreen said it was native goes back.
do
    print("-- native after a lease")
    local W = new_world({
        objects = { "lane_tags lanetag_klipper", "lanetag_klipper" },
        snapshot = {
            ["lane_tags lanetag_klipper"] = { version = "0.14.0" },
            lanetag_klipper = { enabled = true, reader = "PN532", state = "connected", error = "",
                                pending = false, qr_scanning = false, last = nil, screen = "" },
        },
    })
    load_plugin()
    W.after[1].fn()
    check(W.leases[#W.leases] == "helixscreen 300", "claimed while not native")
    W.native = true
    W.sub_fn({ lanetag_klipper = { screen = "helixscreen" } }, false)
    W.after[#W.after].fn()
    check(W.leases[#W.leases] == "helixscreen 0", "lease given back: " .. tostring(W.leases[#W.leases]))
end

-- 2d. HelixScreen before 1.2 has no helix.printer.native: the plugin works as before.
do
    print("-- no native API")
    local W = new_world({
        native_api = false,
        objects = { "lane_tags lanetag_klipper", "lanetag_klipper" },
        snapshot = {
            ["lane_tags lanetag_klipper"] = { version = "0.13.1" },
            lanetag_klipper = { enabled = true, reader = "PN532", state = "connected", error = "",
                                pending = false, qr_scanning = false, last = nil, screen = "" },
        },
    })
    load_plugin()
    W.after[1].fn()
    check(W.leases[#W.leases] == "helixscreen 300", "lease claimed")
end

-- 2e. A LaneTag Bridge with a scale: the page's card, the scale screen and
--     slot-menu weighing go through printer.lanetag_klipper.scale.
do
    print("-- bridge scale")
    local calls = {}
    local action = nil
    local view = function()
        return {
            reader = { state = "connected", name = "LaneTag Bridge 0.2.0" },
            scale = { source = "hx711", state = "connected", grams = 765, settled = true, held = true },
            last = { title = "SUNLU PLA Grass Green", spool_id = 50,
                     spool = { spool_weight = 221, initial_weight = 1000, used_weight = 456, remaining_weight = 544 },
                     filament = { id = 12, weight = 1000, spool_weight = 221 } },
            action = action,
        }
    end
    local W = new_world({
        objects = { "lane_tags lanetag_klipper", "lanetag_klipper" },
        snapshot = {
            ["lane_tags lanetag_klipper"] = { version = "0.15.0" },
            lanetag_klipper = { enabled = true, reader = "LaneTag Bridge", state = "connected", error = "",
                                pending = false, qr_scanning = false, last = nil, screen = "",
                                scale = { source = "hx711", state = "connected", grams = 765, settled = true } },
        },
        call = function(method, params)
            if method == "printer.lanetag_klipper.scale" then
                table.insert(calls, params)
                if params.action then
                    action = { id = #calls, action = params.action, state = "running", message = "" }
                end
                return { result = view() }
            end
            if method == "server.spoolman.proxy" then return { remaining_weight = 544 } end
            return nil, "unexpected " .. method
        end,
    })
    load_plugin()
    local found = false
    for _, f in ipairs(W.subscribed.lanetag_klipper) do found = found or f == "scale" end
    check(found, "subscribed to scale")
    check(S(W, "scale_on") == 1 and S(W, "scale") == "765 g", "page scale card: " .. S(W, "scale"))
    check(S(W, "weigh_label") == "Weigh..." and S(W, "can_tare") == 1, "bridge buttons")

    W.handlers.weigh()
    check(W.opened[#W.opened] == "lanetag__scale", "scale screen opened")
    check(calls[1] and calls[1].hold == 15 and calls[1].action == nil, "poll holds the auto-send")
    check(S(W, "sc_title") == "SUNLU PLA Grass Green (#50)", "title: " .. S(W, "sc_title"))
    check(S(W, "sc_grams") == "765 g" and S(W, "sc_ready") == 1 and S(W, "sc_tare") == 1, "ready to save")
    check(S(W, "sc_weights") == "Empty spool 221 g   Full 1000 g   Left 544 g", "weights: " .. S(W, "sc_weights"))

    W.handlers.sc_empty()
    check(calls[#calls].action == "empty" and calls[#calls].hold == 15, "save empty sent")
    check(S(W, "sc_ready") == 0 and S(W, "sc_msg") == "Save as empty spool...", "busy: " .. S(W, "sc_msg"))
    local n = #calls
    W.handlers.sc_full()
    check(#calls == n, "no second command while one runs")
    action.state = "done"
    W.timers[#W.timers].fn()
    check(W.toasts[#W.toasts] == "success: Save as empty spool: done", "done toast: " .. tostring(W.toasts[#W.toasts]))
    check(S(W, "sc_ready") == 1, "ready again")
    W.handlers.sc_full()
    action.state, action.message = "failed", "Spoolman: no empty spool weight"
    W.timers[#W.timers].fn()
    check(W.toasts[#W.toasts] == "error: Save as full spool: Spoolman: no empty spool weight", "failed toast")
    W.handlers.sc_tare()
    check(calls[#calls].action == "tare", "zero")
    W.handlers.sc_close()
    check(not W.last_overlay.is_open(), "scale screen closed")

    local slot = { unit = 0, slot = 0, label = "Lane 1", spool_id = 50, material = "PLA" }
    check(W.handlers.can_weigh_here(slot) == true, "slot weigh through the bridge")
    W.handlers.weigh_here(slot)
    check(S(W, "task_weigh") == 1 and S(W, "task_grams") == "765 g" and S(W, "task_send") == 1,
        "slot weigh grams: " .. S(W, "task_grams"))
    W.handlers.task_tare()
    check(calls[#calls - 1].action == "tare" and calls[#calls].action == nil, "task zero through the bridge, then a poll")
    W.handlers.task_send()
    check(S(W, "task_state") == 1, "saved: " .. S(W, "task_msg"))
end

-- 2f. Reader port: the picker lists LaneTag for Klipper's USB ports, a tap
--     tries that port only, and the outcome comes back as a toast.
do
    print("-- reader port")
    local calls = {}
    local find = nil
    local W = new_world({
        objects = { "lane_tags lanetag_klipper", "lanetag_klipper" },
        snapshot = {
            ["lane_tags lanetag_klipper"] = { version = "0.15.0" },
            lanetag_klipper = { enabled = true, reader = "", state = "searching", error = "",
                                pending = false, qr_scanning = false, last = nil, screen = "" },
        },
        call = function(method, params)
            if method == "printer.lanetag_klipper.ports" then
                table.insert(calls, params)
                if params.port then
                    find = { id = 1, port = params.port, role = params.role, state = "queued", message = "" }
                end
                return { result = {
                    ports = {
                        { path = "/dev/ttyUSB0", stable = "/dev/serial/by-id/usb-1a86", vid = "1a86", pid = "7523",
                          product = "USB Serial", auto = false, in_use = false, excluded = false },
                        { path = "/dev/ttyACM9", stable = "/dev/ttyACM9", vid = "1d50", pid = "614e",
                          product = "rp2040", auto = false, in_use = true, excluded = true },
                    },
                    reader = { device = "", source = "", state = "searching" },
                    scale = { device = "", source = "" },
                    find = find, printing = false } }
            end
            return nil, "unexpected " .. method
        end,
    })
    load_plugin()
    W.handlers.ports()
    check(W.opened[#W.opened] == "lanetag__picker", "port picker opened")
    check(S(W, "l1_show") == 1 and S(W, "l1_label") == "USB Serial", "free port listed: " .. S(W, "l1_label"))
    check(S(W, "l2_show") == 0, "MCU port not offered")
    W.handlers.lane("1")
    check(calls[#calls].port == "/dev/ttyUSB0" and calls[#calls].role == "reader", "tries that port")
    find.state, find.message = "done", "PN532 v1.6 on /dev/ttyUSB0, kept as /dev/serial/by-id/usb-1a86"
    W.timers[#W.timers].fn()
    check(W.toasts[#W.toasts] == "success: Reader: PN532 v1.6 on /dev/ttyUSB0, kept as /dev/serial/by-id/usb-1a86",
        "kept toast: " .. tostring(W.toasts[#W.toasts]))
    W.handlers.ports()
    W.handlers.pick_cancel()
    check(not W.last_overlay.is_open(), "port picker closed without a cancel")
end

-- 3. Nothing found
do
    print("-- none")
    local W = new_world({ objects = { "extruder" }, http = function() return nil, "x" end })
    load_plugin()
    check(S(W, "mode") == 0, "no source")
    check(W.handlers.can_assign_here({ unit = 0, slot = 0 }) == false, "slot menu item hidden")
end

print(failures == 0 and "ALL OK" or (failures .. " FAILED"))
os.exit(failures == 0 and 0 or 1)
