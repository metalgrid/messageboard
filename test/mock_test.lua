-- Mock test for MessageBoard. Run from the addon folder: luajit test/mock_test.lua
-- Fakes the WoW UI and API, loads MessageBoard.lua, fires events, and checks the results.

local failures = {}
local function check(cond, msg)
	if not cond then failures[#failures + 1] = msg end
end
local function same(got, want, msg)
	check(got == want, (msg or "")..": got "..tostring(got)..", want "..tostring(want))
end

-- ------------------------------------------------------------ fake widgets
local function widget(kind, name)
	local w = { kind = kind, name = name, scripts = {}, shown = true, text = "", children = {} }
	function w:SetPoint() end
	function w:SetAllPoints() end
	function w:SetSize(width, height) self.width, self.height = width, height end
	function w:SetWidth(v) self.width = v end
	function w:SetHeight(v) self.height = v end
	function w:SetText(t) self.text = (t ~= nil and t ~= false) and tostring(t) or "" end
	function w:GetText() return self.text end
	function w:GetTextWidth() return #self.text * 6 end
	function w:SetJustifyH() end
	function w:SetJustifyV() end
	function w:Show() self.shown = true end
	function w:Hide() self.shown = false end
	function w:SetShown(flag) self.shown = flag end
	function w:IsShown() return self.shown end
	function w:SetScript(event, fn) self.scripts[event] = fn end
	function w:HookScript(event, fn)
		local old = self.scripts[event]
		self.scripts[event] = function(s, ...)
			if old then old(s, ...) end
			return fn(s, ...)
		end
	end
	function w:SetID(id) self.id = id end
	function w:GetID() return self.id end
	function w:SetMovable() end
	function w:SetFrameLevel() end
	function w:RegisterForClicks() end
	function w:EnableMouse() end
	function w:RegisterForDrag() end
	function w:SetClampedToScreen() end
	function w:SetFrameStrata() end
	function w:SetAutoFocus() end
	function w:SetHyperlinksEnabled(flag) self.hyperlinks = flag end
	function w:SetMaxLetters() end
	function w:SetEnabled(flag) self.enabled = flag end
	function w:SetHighlightTexture() end
	function w:SetNormalTexture(t) self.normalTexture = t end
	function w:SetPushedTexture() end
	function w:SetNormalAtlas(a) self.normalAtlas = a end
	function w:SetPushedAtlas() end
	function w:SetDisabledAtlas() end
	function w:SetHighlightAtlas() end
	function w:LockHighlight() self.locked = true end
	function w:UnlockHighlight() self.locked = false end
	function w:StartMoving() end
	function w:StopMovingOrSizing() end
	function w:SetTexture(t) self.texture = t end
	function w:SetVertexColor() end
	function w:SetColorTexture() end
	function w:SetTexCoord(...) self.coords = { ... } end
	function w:SetScrollChild(child) self.child = child end
	function w:SetValue(v) self.value = v end
	function w:GetStringHeight()
		if self.text == "" then return 0 end
		return 12 * (1 + select(2, self.text:gsub("\n", "")))
	end
	function w:CreateTexture() return self:CreateChild("Texture") end
	function w:CreateFontString() return self:CreateChild("FontString") end
	function w:GetParent() return self.parent end
	function w:GetWidth() return self.width or 140 end
	function w:GetCenter() return 100, 100 end
	function w:GetEffectiveScale() return 1 end
	function w:SetFocus() self.focused = true end
	function w:HasFocus() return self.focused == true end
	function w:Insert(text) self.text = self.text .. text end
	function w:CreateChild(childKind, childName)
		local child = widget(childKind, childName)
		child.parent = self
		self.children[#self.children + 1] = child
		return child
	end
	function w:RegisterEvent(event) self.events = self.events or {}; self.events[event] = true end
	return w
end

_G.UIParent = widget("Frame")
_G.UISpecialFrames = {}
function CreateFrame(kind, name, parent, template)
	local w = parent and parent:CreateChild(kind, name) or widget(kind, name)
	if template == "UIPanelScrollFrameTemplate" then
		w.ScrollBar = w:CreateChild("Slider")
	end
	if template == "BasicFrameTemplateWithInset" then
		w.TitleText = w:CreateFontString()
	end
	if template == "ButtonFrameTemplate" then
		w.TitleContainer = w:CreateChild("Frame")
		w.TitleContainer.TitleText = w.TitleContainer:CreateFontString()
		function w:SetTitle(text) self.TitleContainer.TitleText:SetText(text) end
		function w:SetPortraitToAsset(texture) self.portraitTexture = texture end
		w.Inset = w:CreateChild("Frame")
	end
	if template == "PanelTabButtonTemplate" then
		w.Left, w.Right = w:CreateChild("Texture"), w:CreateChild("Texture")
		w.Left.width, w.Right.width = 16, 16
		parent.Tabs = parent.Tabs or {}
		parent.Tabs[#parent.Tabs + 1] = w -- the template's parentArray
		w.Text = w:CreateFontString()
	end
	if name then _G[name] = w end
	return w
end
_G.PanelTemplates_SetTab = function(f, id)
	-- like PanelTemplates_UpdateTabs: loops for i = 1, frame.numTabs
	assert(type(f.numTabs) == "number", "PanelTemplates_SetTab: frame.numTabs is nil (call SetNumTabs first)")
	f.selectedTab = id
end
_G.PanelTemplates_TabResize = function(tab) tab.resized = true end
_G.PanelTemplates_SetNumTabs = function(f, n) f.numTabs = n end

-- ------------------------------------------------------------ fake API
local sentChat, sentBN, invited = {}, {}, {}
_G.tinsert = table.insert
_G.tremove = table.remove
_G.wipe = function(t) for k in pairs(t) do t[k] = nil end end
_G.strlower = string.lower
_G.strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
_G.print = print
_G.time = os.time
_G.debugstack = debug.traceback -- WoW global used as the xpcall handler
_G.date = os.date
_G.SlashCmdList = {}
_G.GRAY_FONT_COLOR = { WrapTextInColorCode = function(self, t) return "|cff999999"..t.."|r" end }
_G.RAID_CLASS_COLORS = setmetatable({}, { __index = function(_, class)
	return { WrapTextInColorCode = function(self, t) return "|cff"..class..t.."|r" end }
end })
_G.CLASS_ICON_TCOORDS = setmetatable({}, { __index = function(_, class)
	if class then return { 0.1, 0.2, 0.3, 0.4 } end -- a token has coordinates; nil has none
end })
_G.activeTickers, _G.later = {}, {}
_G.C_Timer = {
	After = function(seconds, fn) later[#later + 1] = fn end,
	NewTicker = function(seconds, fn)
		local ticker = { fn = fn, on = true }
		function ticker:Cancel() self.on = false; activeTickers[self] = nil end
		activeTickers[ticker] = ticker
		return ticker
	end,
}
local function tickerCount()
	local n = 0
	for _ in pairs(activeTickers) do n = n + 1 end
	return n
end
local function runLater()
	local pending = later
	later = {}
	for _, fn in ipairs(pending) do fn() end
end
local function tickAll()
	for _, ticker in pairs(activeTickers) do ticker.fn() end
end
_G.UnitTokenFromGUID = function(guid) return _G.unitTokens[guid] end
_G.UnitIsPlayer = function(token) return token ~= nil end
_G.UnitClass = function() return "Warrior", "WARRIOR" end
_G.UnitLevel = function() return 60 end
_G.UnitName = function() return "Varian Wrynn", nil end
_G.classByGuid = { ["Player-1-1"] = { "PRIEST", "Human" }, ["Player-12-12"] = { "DRUID", "Tauren" } }
_G.GetPlayerInfoByGUID = function(guid)
	local info = classByGuid[guid]
	if info then return "Localized", info[1], info[2], "Scourge" end -- localizedClass, englishClass, localizedRace, englishRace
end
_G.Ambiguate = function(name) return name end
_G.IsInGuild = function() return #guildRoster > 0 end
_G.guildRoster = {}
_G.GetNumGuildMembers = function() return #guildRoster end
_G.GetGuildRosterInfo = function(i) return unpack(guildRoster[i]) end
_G.friends = {}
_G.sentWho, _G.whoResults = {}, {}
_G.LFGParentFrame = { shown = false } -- the Who panel
function LFGParentFrame:IsShown() return self.shown end
_G.hiddenPanels = 0
_G.HideUIPanel = function(f) hiddenPanels = hiddenPanels + 1; f.shown = false end
_G.C_FriendList = {
	GetFriendInfo = function(name) if friends[name] then return name, friends[name] end end,
	SendWho = function(filter) sentWho[#sentWho + 1] = filter end,
	SetWhoToUi = function(flag) C_FriendList.whoToUi = flag end,
	GetNumWhoResults = function() return #whoResults end,
	GetWhoInfo = function(i) return whoResults[i] end,
}
_G.bnAccounts = {} -- [accountID] = { accountName, battleTag, gameAccountInfo = { characterName, classFilename, characterLevel, raceName, areaName } }
_G.C_BattleNet = {
	GetAccountInfoByID = function(id) return bnAccounts[id] end,
	SendWhisper = function(id, text) sentBN[#sentBN + 1] = { id, text } end,
}
_G.inCombat = false
_G.InCombatLockdown = function() return inCombat end
_G.keyboardFocus = nil -- the frame that has the keyboard, as GetCurrentKeyBoardFocus reports it
_G.GetCurrentKeyBoardFocus = function() return keyboardFocus end
_G.tooltipShown = false
_G.GameTooltip = {
	SetOwner = function(self, owner) self.owner = owner end,
	SetText = function(self, text) self.text = text end,
	SetHyperlink = function(self, link) self.link = link end,
	Show = function() tooltipShown = true end,
	Hide = function() tooltipShown = false end,
}
_G.C_LFGList = {
	listing = nil,
	applicants = {},
	GetActiveEntryInfo = function() return C_LFGList.listing end,
	GetActivityFullName = function() return "Deadmines" end,
	GetApplicants = function()
		local ids = {}
		for _, a in ipairs(C_LFGList.applicants) do ids[#ids + 1] = a.id end
		return ids
	end,
	GetApplicantInfo = function(id)
		for _, a in ipairs(C_LFGList.applicants) do
			if a.id == id then return a end
		end
	end,
	GetApplicantMemberInfo = function(id, index)
		for _, a in ipairs(C_LFGList.applicants) do
			if a.id == id then return unpack(a.members[index]) end
		end
	end,
}
_G.C_PartyInfo = {
	canInvite = true, full = false,
	CanInvite = function() return C_PartyInfo.canInvite end,
	IsPartyFull = function() return C_PartyInfo.full end,
	InviteUnit = function(name) invited[#invited + 1] = name end,
}
_G.C_ChatInfo = { SendChatMessage = function(text, chatType, _, target) sentChat[#sentChat + 1] = { text, chatType, target } end }
_G.unitTokens = {}
_G.inGroup, _G.isLeader = false, false
_G.IsInGroup = function() return inGroup end
_G.UnitIsGroupLeader = function() return isLeader end
_G.Minimap = widget("Frame")
_G.cursor = { 0, 0 }
_G.GetCursorPosition = function() return cursor[1], cursor[2] end
_G.blizzardReplyCalls = 0
_G.ChatFrameEditBoxBaseMixin = { ProcessChatType = function(self, msg, index, send) blizzardReplyCalls = blizzardReplyCalls + 1; return index == "REPLY" end }
local blizzardProcessChatType = ChatFrameEditBoxBaseMixin.ProcessChatType
local function editBoxStub()
	local b = { text = "/r hello" }
	function b:SetText(t) self.text = t end
	function b:ClearChat() self.text = ""; self.cleared = true end
	b.ProcessChatType = blizzardProcessChatType -- the frame's own copy, as the client's Mixin() makes it
	ChatFrameUtil.ActivateChat(b) -- the hook installs when the box is first activated
	return b
end
_G.hooksecurefunc = function(table, method, hook)
	local original = table[method]
	table[method] = function(...)
		local a, b, c, d = original(...)
		hook(...)
		return a, b, c, d
	end
end
_G.lastTell, _G.lastTellType = nil, nil
_G.ChatFrameUtil = { GetLastTellTarget = function() return lastTell, lastTellType end, ActivateChat = function(editBox) end }
_G.insertedLinks = {} -- links handed to Blizzard's InsertLink
ChatFrameUtil.InsertLink = function(text) insertedLinks[#insertedLinks + 1] = text; return false end
_G.itemRefs = {} -- links handed to SetItemRef
_G.SetItemRef = function(link, text, button) itemRefs[#itemRefs + 1] = { link, text, button } end
_G.bnNameToId = {}
_G.BNet_GetBNetIDAccount = function(name) return bnNameToId[name] end

-- ------------------------------------------------------------ load the addon
local chunk = assert(loadfile((arg[1] or "MessageBoard.lua")))
chunk("MessageBoard")

same(SLASH_MESSAGEBOARD1, "/mb", "addon slash command")
same(SLASH_MESSAGEBOARD2, nil, "no second slash alias")
local slashCount = 0
for key in pairs(_G) do
	if key:match("^SLASH_") then slashCount = slashCount + 1 end
end
same(slashCount, 1, "only one addon slash command")

local frame = _G.MessageBoardFrame
same(frame.TitleContainer.TitleText.text, "MessageBoard", "window title")
same(BINDING_HEADER_MESSAGEBOARD, "MessageBoard", "key binding category")
local list = _G.MessageBoardList
local chat = _G.MessageBoardChat
local input = _G.MessageBoardInput
local chatText = chat.child.children[1]
-- frame children in creation order: TitleContainer, Inset, status, list, header, headerInfo, chat, input, closeButton, divider, tab1, tab2, tab3
local status, header, headerInfo = frame.children[3], frame.children[5], frame.children[6]
local closeButton = frame.children[9]
local tab1, tab2, tab3 = frame.children[11], frame.children[12], frame.children[13]
local function fire(event, ...) frame.scripts.OnEvent(frame, event, ...) end
local function row(i) return list.child.children[i] end
local function visibleRows()
	local n = 0
	for _, r in ipairs(list.child.children) do if r.shown then n = n + 1 end end
	return n
end
local function whisper(text, sender, guid)
	fire("CHAT_MSG_WHISPER", text, sender, nil, nil, nil, nil, nil, nil, nil, nil, nil, guid)
end
-- event payload: text, playerName, languageName, channelName, fullName, ..., lineID(11), guid(12), bnID(13)
local function bnEvent(event, text, sender, fullName, id)
	fire(event, text, sender, nil, nil, fullName, nil, nil, nil, nil, nil, nil, nil, id)
end
local function bnWhisper(text, sender, fullName, id)
	bnEvent("CHAT_MSG_BN_WHISPER", text, sender, fullName, id)
end
local function clockText(t) return ("[%02d:%02d]"):format(tonumber(date("%H", t)), tonumber(date("%M", t))) end

-- ------------------------------------------------------------ scenario
-- 1. login, no listing: hidden, Messages mode, nothing tracked yet
fire("PLAYER_ENTERING_WORLD")
check(not frame.shown, "window stays hidden at login")
same(status.text, "Messages", "status without listing")
same(frame.selectedTab, 1, "Messages tab selected by default")
same(frame.numTabs, 2, "two tabs while not listed: Messages and History")
check(not tab3.shown, "LFG tab hidden while not listed")
check(tab2.shown, "History tab shown")
same(tab1.text, "Messages", "tab 1 label")
same(tab2.text, "History", "tab 2 label")
same(tab3.text, "LFG", "tab 3 label")

-- 2. a whisper while not listed: recorded and the window opens on Messages
whisper("hello", "Tyrande Whisperwind", "Player-1-1")
check(frame.shown, "a whisper opens the window")
same(frame.selectedTab, 1, "opened on the Messages tab")
same(visibleRows(), 1, "one row")
same(row(1).name.text, "|cffPRIESTTyrande Whisperwind|r", "class from the GUID")
same(row(1).level.text, "?", "level unknown for a stranger")
local t1 = row(1).entry.lines[1].t
check(MessageBoardCharDB and MessageBoardCharDB[1].lines[1].text == "hello", "history saved on the message")
same(MessageBoardCharDB[1].name, "Tyrande Whisperwind", "saved entry name")

-- 3. click: select, conversation with the time, and a Who for the level
row(1).scripts.OnClick(row(1))
same(#sentWho, 1, "row click asked Who")
same(sentWho[1], "n-Tyrande Whisperwind", "Who filter")
same(chatText.text, "|cff999999"..clockText(t1).."|r |cffPRIESTTyrande Whisperwind|r: hello", "chat line with the time of the day")
whoResults = { { fullName = "tyrande whisperwind", classStr = "Priest", filename = "PRIEST", level = 42, raceStr = "Human", area = "Stormwind" } }
fire("WHO_LIST_UPDATE")
same(row(1).level.text, "42", "level from the Who answer")
LFGParentFrame.shown = true -- the client pops the Who panel right after the event
runLater()
same(hiddenPanels, 1, "Who panel closed again after the answer")
check(not LFGParentFrame.shown, "panel hidden")
same(C_FriendList.whoToUi, false, "chat /who output restored")

-- 4. reply
input:SetText("  come along  ")
input.scripts.OnEnterPressed(input)
same(#sentChat, 1, "whisper sent")
same(sentChat[1][1], "come along", "whisper text trimmed")
same(sentChat[1][3], "Tyrande Whisperwind", "whisper target")
fire("CHAT_MSG_WHISPER_INFORM", "come along", "Tyrande Whisperwind")
check(chatText.text:find("You: come along", 1, true), "echo in the conversation")
same(visibleRows(), 1, "echo adds no row")

-- 5. Battle.net whisper: own row, class and level from the account info, reply through Battle.net
bnAccounts[77] = { accountName = "Jaina Proudmoore", gameAccountInfo = { characterName = "Jaina", classFilename = "MAGE", characterLevel = 30, raceName = "Troll", areaName = "Orgrimmar" } }
bnWhisper("yo from bnet", "Jaina#1234", "Jaina Proudmoore", 77)
same(visibleRows(), 2, "Battle.net whisper adds a row")
same(row(2).name.text, "|cffMAGEJaina Proudmoore|r", "Battle.net name and class")
same(row(2).level.text, "30", "Battle.net level from the account info")
row(2).scripts.OnClick(row(2))
same(#sentWho, 1, "no Who for a Battle.net friend")
same(headerInfo.text, "|cff999999Level 30 · Troll · Orgrimmar|r", "Battle.net header info")
input:SetText("bnet reply")
input.scripts.OnEnterPressed(input)
same(#sentBN, 1, "Battle.net whisper sent")
same(sentBN[1][1], 77, "Battle.net account id")
same(sentBN[1][2], "bnet reply", "Battle.net text")
bnEvent("CHAT_MSG_BN_WHISPER_INFORM", "bnet reply", "Jaina#1234", nil, 77)
check(chatText.text:find("You: bnet reply", 1, true), "Battle.net echo in the same conversation")
same(visibleRows(), 2, "Battle.net echo adds no row")
row(2).invite.scripts.OnClick(row(2).invite)
same(invited[1], "Jaina", "Battle.net friend invited by character name")
-- names arrive as empty strings: the account info must supply them
bnAccounts[78] = { accountName = "", battleTag = "Valeera#9999", gameAccountInfo = { characterName = "Valeera", classFilename = "ROGUE", characterLevel = 12 } }
bnWhisper("no name in the event", "", "", 78)
same(visibleRows(), 3, "third row")
same(row(3).name.text, "|cffROGUEValeera#9999|r", "empty accountName falls through to the battle tag")
row(3).scripts.OnClick(row(3))
check(chatText.text:find("Valeera#9999|r: no name in the event", 1, true), "the chat line names the sender")
bnAccounts[79] = { accountName = "Gul'dan", battleTag = "Guldan#1", gameAccountInfo = { characterName = "Guldan", classFilename = "WARLOCK", characterLevel = 9 } }
bnWhisper("real id", "", "", 79)
same(row(4).name.text, "|cffWARLOCKGul'dan|r", "real name preferred over the battle tag")
-- the client's unresolved-name placeholder must never be stored as a name or a sender
bnAccounts[80] = { accountName = "Chen Stormstout", battleTag = "Chen#2", gameAccountInfo = { characterName = "Chen", classFilename = "MONK", characterLevel = 5 } }
bnWhisper("placeholder", "|Ks24|k", "|Ks24|k", 80)
same(row(5).name.text, "|cffMONKChen Stormstout|r", "placeholder name replaced by the account name")
check(row(5).entry.lines[1].from == true, "Battle.net line stores the entry as sender, not a name string")
row(5).scripts.OnClick(row(5))
check(chatText.text:find("|cffMONKChen Stormstout|r: placeholder", 1, true), "the line shows the account name")
check(not chatText.text:find("|Ks24|k", 1, true), "no placeholder in the pane")

-- 6. listing goes live: the LFG tab opens; whispers while listed belong to it
C_LFGList.applicants = { { id = 7, numMembers = 1, members = { { "Grommash Hellscream", "WARRIOR", "Warrior", 20 } } } }
guildRoster = { { "Khadgar", "Officer", 1, 45, "Mage", "Stormwind", "", "", true, "", "MAGE" } }
C_LFGList.listing = { activityIDs = { 1 }, name = "" }
fire("LFG_LIST_ACTIVE_ENTRY_UPDATE", true)
same(frame.selectedTab, 3, "listing opens the LFG tab")
same(frame.numTabs, 3, "three tabs while listed")
check(tab3.shown, "LFG tab shown while listed")
same(status.text, "Listed: Deadmines", "status with listing")
same(visibleRows(), 0, "LFG tab starts empty")
SlashCmdList.MESSAGEBOARD("") -- hide
check(not frame.shown, "hidden by /mb")
whisper("inv plz", "Grommash Hellscream", "Player-2-2")
check(frame.shown, "a whisper while listed opens the window on the LFG tab")
same(frame.selectedTab, 3, "opened on the LFG tab")
same(visibleRows(), 1, "LFG tab shows the applicant only")
same(row(1).level.text, "20", "applicant level")
whisper("yo", "Khadgar", "Player-4-4")
same(visibleRows(), 2, "guild member joined the LFG view")
same(row(2).level.text, "45", "guild member level from the roster")
tab1.scripts.OnClick(tab1)
same(frame.selectedTab, 1, "Messages tab by click")
same(visibleRows(), 5, "Messages tab hides the conversations of the live listing")
tab3.scripts.OnClick(tab3)
same(frame.selectedTab, 3, "LFG tab by click")
same(visibleRows(), 2, "LFG tab again")
whisper("still me", "Tyrande Whisperwind", "Player-1-1") -- an existing session from before the listing
same(visibleRows(), 2, "an existing conversation does not enter the LFG view")
-- in a group but not the leader: the LFG tab goes away even if the listing entry lingers
inGroup, isLeader = true, false
fire("PARTY_LEADER_CHANGED")
same(frame.numTabs, 2, "LFG tab hidden when not the leader")
isLeader = true
fire("PARTY_LEADER_CHANGED")
same(frame.numTabs, 3, "LFG tab back when we lead")
inGroup, isLeader = false, false

-- 6b. attention: inactive tab blinks, unselected rows get a blue background
C_LFGList.listing = nil
fire("LFG_LIST_ACTIVE_ENTRY_UPDATE", false)
SlashCmdList.MESSAGEBOARD("reset")
whisper("before the listing", "Medivh", "Player-41-41") -- a session that exists before the listing
row(1).scripts.OnClick(row(1))
C_LFGList.listing = { activityIDs = { 1 }, name = "" }
fire("LFG_LIST_ACTIVE_ENTRY_UPDATE", true) -- on the LFG tab, empty
whisper("from the listing", "Thrall", "Player-40-40")
same(visibleRows(), 1, "new conversation during the listing is in the LFG view")
check(row(1).bg.shown, "a message in an unfocused conversation gets the blue background")
row(1).scripts.OnClick(row(1)) -- select it
check(not row(1).bg.shown, "selecting clears the background")
whisper("again", "Thrall", "Player-40-40")
check(not row(1).bg.shown, "message for the selected conversation: no background")
check(tickerCount(), 0, "message for the visible view: no tab flash")
whisper("not lfg", "Medivh", "Player-41-41") -- pre-existing session: Messages only
check(tickerCount() == 1, "message outside the LFG view while on the LFG tab: Messages tab flashes")
local overlay = tab1.children[#tab1.children]
check(overlay.shown, "overlay on")
tickAll()
check(not overlay.shown, "overlay blinks")
tickAll()
check(overlay.shown, "overlay blinks back")
tab1.scripts.OnClick(tab1) -- open Messages
same(tickerCount(), 0, "opening the flashing tab stops the flash")
check(not overlay.shown, "overlay hidden after the switch")
same(visibleRows(), 1, "Messages hides the conversation of the live listing")
same(row(1).name.text, "Medivh", "the pre-existing session is here")
check(not row(1).bg.shown, "Messages restores Medivh, selected before the listing, so no background")
row(1).scripts.OnClick(row(1))
whisper("lead again", "Thrall", "Player-40-40") -- LFG conversation while on Messages
check(tickerCount() == 1, "message in the LFG view while on Messages: LFG tab flashes")
tab3.scripts.OnClick(tab3)
same(tickerCount(), 0, "opening the LFG tab stops its flash")
same(visibleRows(), 1, "the LFG tab shows it")
same(row(1).name.text, "Thrall", "back on the LFG tab")
check(not row(1).bg.shown, "the LFG tab restores Thrall as its selection")
check(row(1).lfg.shown, "LFG icon on a conversation from the listing")
C_LFGList.listing = nil
fire("LFG_LIST_ACTIVE_ENTRY_UPDATE", false)

-- 7. delist: LFG view emptied, back on Messages, history kept
C_LFGList.listing = nil
fire("LFG_LIST_ACTIVE_ENTRY_UPDATE", false)
same(frame.selectedTab, 1, "back on the Messages tab after delist")
same(frame.numTabs, 2, "LFG tab hidden after delist, Messages and History stay")
check(not tab3.shown, "LFG tab hidden after delist")
tab3.scripts.OnClick(tab3)
same(visibleRows(), 0, "LFG view empty after delist")
tab1.scripts.OnClick(tab1)
same(visibleRows(), 2, "history kept on Messages")

-- 8. history reloads at login, sorted by last activity; old duplicate name forms merge into one
SlashCmdList.MESSAGEBOARD("reset")
same(visibleRows(), 0, "reset clears the board")
same(#MessageBoardCharDB, 0, "reset clears the saved history")
bnAccounts[14] = { accountName = "Malfurion Stormrage", battleTag = "Cenarius#1", gameAccountInfo = { characterName = "Malfurion", classFilename = "DRUID", characterLevel = 21 } }
MessageBoardCharDB = {
	-- an old save: a Battle.net entry with a placeholder name, placeholder senders and doubled lines
	{ key = "bn:14", kind = "bn", name = "|Ks24|k", bnID = 14, lines = {
		{ t = t1 - 30, from = "|Ks24|k", text = "yo" }, { t = t1 - 30, from = "|Ks24|k", text = "yo" },
		{ t = t1 - 20, from = nil, text = "hi back" }, { t = t1 - 20, from = nil, text = "hi back" }, { t = t1 - 20, from = nil, text = "hi back" },
	} },
	{ key = "Uther Lightbringer", kind = "char", name = "Uther Lightbringer", class = "PALADIN", level = 70, lines = { { t = t1, from = "Uther Lightbringer", text = "remember me?" } } },
	{ key = "bn:5", kind = "bn", name = "Anduin Wrynn", bnID = 5, lines = {} },
	-- an older save split one person in two: incoming "Kael'thas Sunstrider" and the echo target "Kael'thas-Sunstrider"
	{ key = "Kael'thas Sunstrider", kind = "char", name = "Kael'thas Sunstrider", class = "MAGE", lines = { { t = t1 - 100, from = "Kael'thas Sunstrider", text = "first" }, { t = t1 - 50, from = "Kael'thas Sunstrider", text = "third" } } },
	{ key = "Kael'thas-Sunstrider", kind = "char", name = "Kael'thas-Sunstrider", level = 33, lines = { { t = t1 - 75, from = nil, text = "second" } } },
}
fire("PLAYER_ENTERING_WORLD")
fire("BN_INFO_CHANGED")
same(visibleRows(), 0, "restored conversations are not open on Messages")
tab2.scripts.OnClick(tab2) -- History
same(frame.selectedTab, 2, "History tab")
same(visibleRows(), 4, "restored conversations on History, duplicates merged")
same(row(3).name.text, "|cffDRUIDMalfurion Stormrage|r", "Battle.net entry renamed from the account info, not the placeholder")
same(#row(3).entry.lines, 2, "doubled lines collapsed on load")
row(3).scripts.OnClick(row(3))
check(chatText.text:find("] Malfurion Stormrage: yo|r", 1, true) and chatText.text:find("You: hi back", 1, true), "Battle.net history lines rendered with the resolved name")
check(not chatText.text:find("Cenarius", 1, true), "the account name replaces the battle tag")
same(#MessageBoardCharDB, 4, "saved history rewritten clean")
local saved14 = nil
for _, r in ipairs(MessageBoardCharDB) do if r.key == "bn:14" then saved14 = r end end
check(saved14 and saved14.name == "Malfurion Stormrage", "clean name saved")
same(row(1).name.text, "Anduin Wrynn", "empty conversations sort first")
same(row(2).name.text, "|cffMAGEKael'thas Sunstrider|r", "merged entry keeps the spaced name and the class")
same(row(2).level.text, "33", "merged entry keeps the level from the other record")
row(2).scripts.OnClick(row(2))
check(not closeButton.shown, "no close button for a History conversation")
local mergedText = chatText.text
check(mergedText:find("Kael'thas Sunstrider: first", 1, true) and mergedText:find("You: second", 1, true) and mergedText:find("Kael'thas Sunstrider: third", 1, true), "merged lines, drawn plain")
check(mergedText:find("|cff999999[", 1, true) == 1, "history lines are gray")
check(not mergedText:find("|cffMAGE", 1, true), "no class color on history lines")
check(mergedText:find("first", 1, true) < mergedText:find("second", 1, true) and mergedText:find("second", 1, true) < mergedText:find("third", 1, true), "merged lines in time order")
same(select(2, mergedText:gsub("--- End of conversation history ---", "")), 1, "one end-of-history marker")
check(mergedText:find("--- End of conversation history ---", 1, true) > mergedText:find("third", 1, true), "marker after the last history line")
-- activity moves the conversation to Messages, below the marker, in normal colors
whisper("fresh", "Kael'thas Sunstrider", "Player-31-31")
same(visibleRows(), 3, "the conversation left History")
check(tickerCount() == 1, "Messages flashes: the message landed there")
tab1.scripts.OnClick(tab1)
same(tickerCount(), 0, "opening Messages stops the flash")
same(header.text, "Select a player on the left", "Messages had no selection of its own yet")
row(1).scripts.OnClick(row(1))
local liveText = chatText.text
check(liveText:find("|cffMAGEKael'thas Sunstrider|r: fresh", 1, true), "live line in class color")
check(liveText:find("|cffMAGEKael'thas Sunstrider|r: fresh", 1, true) > liveText:find("--- End of conversation history ---", 1, true), "live line after the marker")
same(row(1).name.text, "|cffMAGEKael'thas Sunstrider|r", "on Messages now")
check(closeButton.shown, "close button for an open conversation")
check(not row(1).lfg.shown, "no LFG icon on a plain conversation")
-- the close button moves it back to History
closeButton.scripts.OnClick(closeButton)
same(visibleRows(), 0, "closed conversation leaves Messages")
same(header.text, "Select a player on the left", "nothing selected after closing")
tab2.scripts.OnClick(tab2)
same(visibleRows(), 4, "back on History")
same(row(3).name.text, "|cffPALADINUther Lightbringer|r", "restored class")
same(row(3).level.text, "70", "restored level")
row(3).scripts.OnClick(row(3))
check(chatText.text:find("Uther Lightbringer: remember me?", 1, true), "restored conversation, plain name")
same(select(2, chatText.text:gsub("--- End of conversation history ---", "")), 1, "marker on a restored conversation")
same(#MessageBoardCharDB, 4, "saved history unchanged by closing")

-- 8b. live: incoming "Tirion Fordring" and our echo to "Tirion-Fordring" is one conversation
whisper("yo", "Tirion Fordring", "Player-30-30")
fire("CHAT_MSG_WHISPER_INFORM", "yo back", "Tirion-Fordring")
tab1.scripts.OnClick(tab1)
same(visibleRows(), 1, "the new conversation is open on Messages")
same(row(1).name.text, "Tirion Fordring", "spaced display form kept")
row(1).scripts.OnClick(row(1))
check(chatText.text:find("You: yo back", 1, true), "echo lands in the same conversation")
check(not chatText.text:find("--- End of conversation history ---", 1, true), "no marker without history")
-- closing selects the most recently active other open conversation
whisper("hi", "Sylvanas Windrunner", "Player-50-50")
whisper("hi", "Baine Bloodhoof", "Player-51-51")
same(visibleRows(), 3, "three open conversations")
same(row(1).name.text, "Tirion Fordring", "ordered by activity: Tirion oldest")
row(2).scripts.OnClick(row(2)) -- Sylvanas
same(header.text, "Sylvanas Windrunner", "Sylvanas selected")
closeButton.scripts.OnClick(closeButton)
same(header.text, "Baine Bloodhoof", "closing Sylvanas selects Baine, the most recent other")
same(visibleRows(), 2, "Sylvanas is on History now")
closeButton.scripts.OnClick(closeButton)
same(header.text, "Tirion Fordring", "closing Baine selects Tirion")
closeButton.scripts.OnClick(closeButton)
same(header.text, "Select a player on the left", "nothing left to select")
check(not closeButton.shown, "close button hidden without a selection")
tab2.scripts.OnClick(tab2) -- History holds them all
same(visibleRows(), 7, "History: four restored, Kael'thas Sunstrider, Sylvanas, Baine")
-- each tab remembers its own selection
row(1).scripts.OnClick(row(1)) -- Anduin Wrynn on History
same(header.text, "Anduin Wrynn", "selected on History")
tab1.scripts.OnClick(tab1)
same(header.text, "Select a player on the left", "Messages selection is separate (nothing now)")
whisper("back", "Tirion Fordring", "Player-30-30")
row(1).scripts.OnClick(row(1))
same(header.text, "Tirion Fordring", "selected on Messages")
tab2.scripts.OnClick(tab2)
same(header.text, "Anduin Wrynn", "History restores its selection")
tab1.scripts.OnClick(tab1)
same(header.text, "Tirion Fordring", "Messages restores its selection")
-- sending to a History conversation from the History tab: it opens on Messages, switched and selected
tab2.scripts.OnClick(tab2)
local sylvanasRow = nil
for i = 1, 7 do if row(i).entry and row(i).entry.name == "Sylvanas Windrunner" then sylvanasRow = row(i) end end
sylvanasRow.scripts.OnClick(sylvanasRow)
same(header.text, "Sylvanas Windrunner", "Sylvanas selected on History")
input:SetText("sylvanas, you there?")
input.scripts.OnEnterPressed(input)
fire("CHAT_MSG_WHISPER_INFORM", "sylvanas, you there?", "Sylvanas Windrunner")
same(frame.selectedTab, 1, "switched to Messages")
same(header.text, "Sylvanas Windrunner", "Sylvanas selected on Messages")
same(visibleRows(), 2, "Sylvanas is open on Messages")
check(chatText.text:find("You: sylvanas, you there?", 1, true), "her conversation continues in the pane")
tab2.scripts.OnClick(tab2)
same(visibleRows(), 5, "Sylvanas left History (Tirion had already left)")
tab1.scripts.OnClick(tab1)

-- 9. trimming: only the newest MAX_ENTRIES conversations are kept
for i = 1, 60 do
	whisper("spam "..i, "Hogger "..i, "Player-"..i)
end
same(visibleRows(), 50, "fifty conversations kept")
same(row(1).name.text, "Hogger 11", "the two restored and ten spam conversations dropped; newest last")
same(#MessageBoardCharDB, 50, "saved history trimmed too")
whisper("spam again", "Hogger 12", "Player-12")
same(visibleRows(), 50, "a new message moves the conversation to the end without growing the list")
same(row(50).name.text, "Hogger 12", "re-activated conversation is last")

-- 10. hidden in combat, shown again after combat; a whisper opens a closed window
SlashCmdList.MESSAGEBOARD("reset")
if not frame.shown then SlashCmdList.MESSAGEBOARD("") end
check(frame.shown, "shown before combat")
inCombat = true
fire("PLAYER_REGEN_DISABLED")
check(not frame.shown, "hidden in combat")
whisper("in combat", "Rexxar", "Player-7-7")
check(not frame.shown, "stays hidden during combat")
inCombat = false
fire("PLAYER_REGEN_ENABLED")
check(frame.shown, "shown again after combat")
SlashCmdList.MESSAGEBOARD("") -- hide
check(not frame.shown, "hidden by /mb")
inCombat = true
fire("PLAYER_REGEN_DISABLED")
inCombat = false
fire("PLAYER_REGEN_ENABLED")
check(not frame.shown, "stays hidden when the user closed it")
SlashCmdList.MESSAGEBOARD("reset")

-- 11. the blocked-action listener must not error
fire("ADDON_ACTION_BLOCKED", "MessageBoard", "SendWho()")

-- 12. minimap button: click toggles the window, drag moves it and saves the angle
local minimapButton = _G.MessageBoardMinimapButton
check(minimapButton.parent == Minimap, "minimap button parented to the minimap")
same(minimapButton.children[2].texture, "Interface\\LFGFrame\\UI-LFG-PORTRAIT", "minimap icon")
if frame.shown then SlashCmdList.MESSAGEBOARD("") end
minimapButton.scripts.OnClick(minimapButton)
check(frame.shown, "minimap click shows the window")
minimapButton.scripts.OnClick(minimapButton)
check(not frame.shown, "minimap click hides the window")
minimapButton.scripts.OnClick(minimapButton)
check(frame.shown, "shown again for the next steps")
same(MessageBoardDB.minimapAngle, nil, "default angle until dragged")
minimapButton.scripts.OnDragStart(minimapButton)
cursor = { 200, 100 } -- straight right of the center
check(minimapButton.scripts.OnUpdate ~= nil, "dragging")
minimapButton.scripts.OnUpdate(minimapButton)
same(math.floor(MessageBoardDB.minimapAngle + 0.5), 0, "angle to the right of the minimap")
cursor = { 100, 200 } -- straight above the center
minimapButton.scripts.OnUpdate(minimapButton)
same(math.floor(MessageBoardDB.minimapAngle + 0.5), 90, "angle above the minimap")
minimapButton.scripts.OnDragStop(minimapButton)
check(minimapButton.scripts.OnUpdate == nil, "drag ended")

-- 13. /r in the Blizzard chat box: the board takes the message into its own input box
-- The client copies the mixin onto each frame, so the hook goes on the frame when it is activated.
SlashCmdList.MESSAGEBOARD("reset")
whisper("earlier", "Vol'jin", "Player-20-20")
SlashCmdList.MESSAGEBOARD("") -- hide
lastTell, lastTellType = "Vol'jin", "WHISPER"
local sentBefore = #sentChat
local editBox = editBoxStub()
check(editBox.ProcessChatType ~= blizzardProcessChatType, "/r hook installed on the edit box at its first activation")
same(ChatFrameEditBoxBaseMixin.ProcessChatType, blizzardProcessChatType, "the mixin table is left alone")
local hookedProcessChatType = editBox.ProcessChatType
input.focused = nil
local handled = editBox:ProcessChatType("hello there", "REPLY", 1)
same(handled, true, "the reply is handled by us")
check(frame.shown, "/r opens the window")
same(frame.selectedTab, 1, "on the Messages tab")
same(header.text, "Vol'jin", "character reply target selected")
same(input:GetText(), "hello there", "message moved into our input box")
check(input.focused, "our input box has focus")
same(editBox.text, "", "the Blizzard box is empty, so SendText sends nothing")
check(editBox.cleared, "the Blizzard box was cleared")
same(#sentChat, sentBefore, "nothing is sent until the user presses Enter in our box")
input.scripts.OnEnterPressed(input)
same(#sentChat, sentBefore + 1, "Enter in our box sends the reply")
same(sentChat[#sentChat][3], "Vol'jin", "to the reply target")
SlashCmdList.MESSAGEBOARD("") -- hide
bnNameToId["Jaina#1234"] = 77
lastTell, lastTellType = "Jaina#1234", "BN_WHISPER"
handled = editBoxStub():ProcessChatType("hi", "REPLY", 1)
same(handled, true, "Battle.net reply handled")
same(header.text, "|cffMAGEJaina Proudmoore|r", "Battle.net reply target selected")
SlashCmdList.MESSAGEBOARD("") -- hide
lastTell, lastTellType = "Vol'jin", "WHISPER"
handled = editBoxStub():ProcessChatType("", "REPLY", 1)
check(frame.shown, "/r with no text still opens the board")
same(input:GetText(), "", "empty message: empty input box")
check(input.focused, "input box focused for typing")
SlashCmdList.MESSAGEBOARD("") -- hide
input.focused = nil
handled = editBoxStub():ProcessChatType("", "REPLY", 0) -- the space right after "/r"
same(handled, true, "/r followed by a space is taken over too")
check(frame.shown, "the board opens on the space")
check(input.focused, "input box focused for typing")
SlashCmdList.MESSAGEBOARD("") -- hide
lastTell = nil
handled = editBoxStub():ProcessChatType("hi", "REPLY", 1)
check(not frame.shown, "/r without a last tell leaves the window closed")
check(blizzardReplyCalls == 1, "falls back to Blizzard when there is no target")
handled = editBoxStub():ProcessChatType("hi", "SAY", 0)
same(blizzardReplyCalls, 2, "no-target case and other chat types go to Blizzard unchanged")
ChatFrameUtil.ActivateChat(editBox) -- the box is activated again: no second hook
same(editBox.ProcessChatType, hookedProcessChatType, "a second activation does not hook again")

-- 14. the history cannot be lost: empty save restored from the previous session's copy; logout keeps a copy
SlashCmdList.MESSAGEBOARD("reset")
MessageBoardCharBackup = { { key = "Turalyon", kind = "char", name = "Turalyon", class = "PALADIN", level = 80, lines = { { t = t1, from = "Turalyon", text = "still here" } } } }
MessageBoardCharDB = {}
fire("PLAYER_ENTERING_WORLD")
tab2.scripts.OnClick(tab2) -- History
same(visibleRows(), 1, "history restored from the previous session's copy")
same(row(1).name.text, "|cffPALADINTuralyon|r", "restored record")
same(#MessageBoardCharDB, 1, "and written back as the save")
same(#MessageBoardCharBackup, 1, "the copy is the file as it was at login")
whisper("hello", "Alleria Windrunner", "Player-60-60")
fire("PLAYER_LEAVING_WORLD")
same(#MessageBoardCharDB, 2, "logout saves both conversations")
same(#MessageBoardCharBackup, 1, "the copy still holds the previous session's file")
fire("PLAYER_ENTERING_WORLD")
tab1.scripts.OnClick(tab1)
same(visibleRows(), 0, "normal load: nothing open on Messages")
tab2.scripts.OnClick(tab2)
same(visibleRows(), 2, "both on History")
-- /r with a placeholder as the tell target never stores the placeholder
SlashCmdList.MESSAGEBOARD("reset")
bnAccounts[90] = { accountName = "Velen", battleTag = "Velen#9", gameAccountInfo = { characterName = "Velen", classFilename = "PRIEST", characterLevel = 3 } }
bnNameToId["|Ks16|k"] = 90
lastTell, lastTellType = "|Ks16|k", "BN_WHISPER"
editBoxStub():ProcessChatType("hi", "REPLY", 1)
same(header.text, "|cffPRIESTVelen|r", "/r target placeholder replaced by the account name")
fire("PLAYER_LEAVING_WORLD")
check(not MessageBoardCharDB[1].name:find("|K"), "no placeholder in the saved name")

-- 15. the key binding toggles the board, and does nothing in combat
SlashCmdList.MESSAGEBOARD("reset")
if not frame.shown then SlashCmdList.MESSAGEBOARD("") end
check(frame.shown, "shown before the binding")
MessageBoardBinding_Toggle()
check(not frame.shown, "binding hides the board")
inCombat = true
MessageBoardBinding_Toggle()
check(not frame.shown, "binding ignored in combat")
inCombat = false
MessageBoardBinding_Toggle()
check(frame.shown, "binding shows the board")
-- an edit box with the keyboard keeps its keys: Shift-M must still type "M"
SlashCmdList.MESSAGEBOARD("") -- hide
keyboardFocus = input
MessageBoardBinding_Toggle()
check(not frame.shown, "binding does nothing while an edit box has focus")
SlashCmdList.MESSAGEBOARD("") -- show
keyboardFocus = nil
input.focused = nil
MessageBoardBinding_Toggle()
check(not frame.shown, "binding hides the board when no edit box has focus")
input.focused = nil
MessageBoardBinding_Toggle()
check(frame.shown, "binding shows the board")
check(not input.focused, "focus waits a frame, so the key that opened the board does not land in the input box")
runLater()
check(input.focused, "the binding gives the input box focus when it opens the board")

-- 16. Shift-click on an item with our input box focused: the link goes into our box
input:SetText("")
input.focused = nil
insertedLinks = {}
ChatFrameUtil.InsertLink("|Hitem:19019|h[Thunderfury]|h")
same(input:GetText(), "", "no focus: the link is not ours")
same(#insertedLinks, 1, "no focus: the link goes to Blizzard")
input:SetText("look: ")
input.focused = true
local linked = ChatFrameUtil.InsertLink("|Hitem:19019|h[Thunderfury]|h")
same(linked, true, "our box accepted the link")
same(input:GetText(), "look: |Hitem:19019|h[Thunderfury]|h", "link inserted into our input box")
same(#insertedLinks, 1, "Blizzard's InsertLink is not called when our box has focus")
input.focused = nil

-- 17. links in the conversation pane: tooltip on hover, SetItemRef on click
local pane = chat.child
check(pane.hyperlinks == true, "hyperlinks enabled in the conversation pane")
itemRefs = {}
pane.scripts.OnHyperlinkEnter(pane, "|Hitem:19019|h[Thunderfury]|h")
check(tooltipShown, "item link shows a tooltip on hover")
same(GameTooltip.link, "|Hitem:19019|h[Thunderfury]|h", "tooltip shows the hovered link")
same(GameTooltip.owner, pane, "tooltip owned by the pane")
pane.scripts.OnHyperlinkLeave(pane)
check(not tooltipShown, "tooltip hidden when the link is left")
pane.scripts.OnHyperlinkClick(pane, "|Hitem:19019|h[Thunderfury]|h", "[Thunderfury]", "LeftButton")
same(#itemRefs, 1, "click goes to SetItemRef")
same(itemRefs[1][1], "|Hitem:19019|h[Thunderfury]|h", "clicked link passed on")
pane.scripts.OnHyperlinkEnter(pane, "|Hplayer:Arthas|h[Arthas]|h")
check(not tooltipShown, "no tooltip for a player link")
same(BINDING_NAME_MESSAGEBOARD_TOGGLE, "Open or close the board", "label for the Key Bindings panel")

-- ------------------------------------------------------------ result
if #failures > 0 then
	print("FAILED " .. #failures .. " check(s):")
	for _, msg in ipairs(failures) do print("  - " .. msg) end
	os.exit(1)
end
print("mock test: all checks passed")
