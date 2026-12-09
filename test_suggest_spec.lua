-- "Suggest a move": in 1-player mode, on the human's turn, the Hard engine
-- marks a legal line for the human's side, without drawing it. It is never
-- offered when the game is over, against a second human, or on the
-- computer's turn, and a line drawn, an undo or a new game drops it, even
-- one still being worked out.
local DIR = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"
package.path = DIR .. "?.lua;" .. package.path

describe("Dots and Boxes suggest a move", function()
    local saved = {}
    local Screen, Board

    -- Every other module is a stub: any field is another stub, and calling
    -- one returns its last argument, so Class:extend{} returns its table
    -- and _("x") returns "x".
    local function stub()
        return setmetatable({}, {
            __index = function(t, k) local s = stub(); rawset(t, k, s); return s end,
            __call  = function(_, a, b) if b ~= nil then return b end return a end,
        })
    end
    local function stubSearcher(name)
        return function() return stub() end, name
    end

    setup(function()
        for k, v in pairs(package.loaded) do saved[k] = v end
        for _, name in ipairs{ "screen_base", "menu_helper", "i18n", "grid_widget_base",
                                "ui/uimanager" } do
            package.loaded[name] = stub()
        end
        local searchers = package.searchers or package.loaders
        searchers[#searchers + 1] = stubSearcher
        Screen = dofile(DIR .. "screen.lua")
        Board = package.loaded[DIR .. "board"]
    end)

    teardown(function()
        local searchers = package.searchers or package.loaders
        for i = #searchers, 1, -1 do
            if searchers[i] == stubSearcher then table.remove(searchers, i) end
        end
        for k in pairs(package.loaded) do
            if saved[k] == nil then package.loaded[k] = nil end
        end
        for k, v in pairs(saved) do package.loaded[k] = v end
    end)

    -- A screen on a fresh 3×3 game (methods it does not define do nothing);
    -- deferred actions queue up in `pending` until run by hand, and
    -- cancelScheduled drops them as ScreenBase does.
    local function newScreen(settings)
        settings = settings or {}
        settings.size = settings.size or 3
        local scr
        scr = setmetatable({
            plugin = {
                getSetting  = function(_, k, d) if settings[k] == nil then return d end return settings[k] end,
                saveSetting = function(_, k, v) settings[k] = v end,
                saveState   = function() end,
            },
            board_widget = { refresh = function() end },
            pending      = {},
            schedule     = function(self, _, fn) self.pending[#self.pending + 1] = fn end,
            cancelScheduled = function(self) self.pending = {} end,
            buildLayout  = function(self) self.board_widget = { refresh = function() end,
                                                                  suggestion = self.suggestion } end,
            updateStatus = function(self, msg)
                if not msg and self.suggestion then msg = "Suggested move highlighted" end
                self.status = msg
            end,
        }, { __index = function(_, k)
            if Screen[k] ~= nil then return Screen[k] end
            -- Plain fields the screen keeps; anything else is a method that does nothing.
            if k == "suggestion" or k == "_suggest_seq" or k == "ai_pending"
                or k == "status" then return nil end
            return function() end
        end })
        scr.board = Board:new{ n = 3 }
        return scr
    end

    local function runPending(scr)
        local list = scr.pending
        scr.pending = {}
        for _, fn in ipairs(list) do fn() end
    end

    local function snapshot(b) return table.concat(b.drawn, ",") .. "|" .. b.turn end

    it("marks an undrawn line for the human's side and does not draw it", function()
        for _, color in ipairs{ 1, 2 } do
            local scr = newScreen{ player_color = color }
            if color == 2 then scr.board:play(1) end  -- the computer (Black) opened
            assert.equals(color, scr.board.turn)
            local before = snapshot(scr.board)
            scr:onSuggest()
            assert.equals("Thinking…", scr.status)
            assert.is_nil(scr.suggestion)
            runPending(scr)
            local e = scr.suggestion
            assert.is_number(e)
            assert.equals(0, scr.board.drawn[e])
            assert.equals(e, scr.board_widget.suggestion)
            assert.equals(before, snapshot(scr.board))
            assert.equals("Suggested move highlighted", scr.status)
        end
    end)

    it("takes a box on offer", function()
        local scr = newScreen()
        local b = scr.board
        -- Three sides of the top-left box, the last by the computer.
        b:play(b:hEdge(1, 1)); b:play(b:vEdge(1, 1)); b:play(b:hEdge(2, 1))
        assert.equals(2, b.turn)
        b:play(b:hEdge(4, 3))   -- the computer's reply elsewhere
        assert.equals(1, b.turn)
        scr:onSuggest()
        runPending(scr)
        assert.equals(b:vEdge(1, 2), scr.suggestion)
    end)

    it("is not offered when the game is over, against a human, or on the computer's turn", function()
        local scr = newScreen{ players = 2 }
        assert.is_false(scr:canSuggest())
        scr:onSuggest()
        assert.equals(0, #scr.pending)

        scr = newScreen{ player_color = 2 }   -- Black, the computer, opens
        assert.is_false(scr:canSuggest())

        scr = newScreen()
        scr.board.status = "ended"
        assert.is_false(scr:canSuggest())
        scr:onSuggest()
        assert.equals(0, #scr.pending)
    end)

    it("is dropped by undo and by a new game, even while being worked out", function()
        local scr = newScreen()
        scr.board:play(1); scr.board:play(2)          -- player, then computer
        scr:onSuggest()
        local stale = scr.pending[1]
        scr:onUndo()
        assert.equals(0, #scr.pending)
        stale()   -- an action that ran anyway must not mark the position undone
        assert.is_nil(scr.suggestion)

        scr.board:play(1); scr.board:play(2)
        scr:onSuggest()
        runPending(scr)
        assert.is_number(scr.suggestion)
        scr:onUndo()
        assert.is_nil(scr.suggestion)

        scr:onSuggest()
        stale = scr.pending[1]
        scr:onNewGame()
        stale()
        assert.is_nil(scr.suggestion)
    end)

    it("is cleared by the line drawn, and kept by a tap on a drawn line", function()
        local scr = newScreen()
        scr.board:play(1); scr.board:play(2)
        scr:onSuggest()
        runPending(scr)
        local e = scr.suggestion
        scr:onEdgeAction(1)             -- already drawn: nothing happens
        assert.equals(e, scr.suggestion)
        scr:onEdgeAction(e)
        assert.is_nil(scr.suggestion)
        assert.is_nil(scr.board_widget.suggestion)
    end)
end)
