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
        subjects = {}, handlers = {}, gcodes = {}, http_log = {}, toasts = {},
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
                local h = { open = true }
                h.is_open = function() return h.open end
                h.close = function() h.open = false end
                if attrs and attrs.on_open then attrs.on_open() end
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
        },
        moonraker = {
            call = function(method)
                if method == "printer.objects.list" then return { objects = opts.objects or {} } end
                return nil, "unexpected " .. method
            end,
            query = function(want)
                local out = {}
                for _, name in ipairs(opts.objects or {}) do
                    if want[name] then out[name] = { state = "x" } end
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
            after = function(ms, fn) local t = { fn = fn, cancel = function() end }; return t end,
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
    check(#W.toasts == 1, "toast on new station scan")
    check(W.overlays == 1, "page opened when waiting")
    check(#W.tables.slots.rows == 2, "slots table filled")
    W.tables.slots.spec.on_activate("2")
    check(W.last_confirm and W.last_confirm.title == "Send to Slot 2", "confirm before assign")
    W.last_confirm.o.on_confirm()
    check(W.http_log[#W.http_log] == 'POST http://10.0.1.197/api/assign {"slot":2}', "assign POST: " .. W.http_log[#W.http_log])

    W.handlers.tare()
    check(W.http_log[#W.http_log] == 'POST http://10.0.1.197/api/scale {"tare":true}', "tare POST")
    W.handlers.assign_here({ unit = 0, slot = 0, label = "T0" })
    check(W.http_log[#W.http_log] == 'POST http://10.0.1.197/api/assign {"slot":1}', "slot-menu assign POST")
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
