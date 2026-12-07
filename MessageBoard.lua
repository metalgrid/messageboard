-- MessageBoard: whisper board (WoW: Forever, Interface 16001).
-- Tab "Messages": every whisper, character and Battle.net, with history across sessions.
-- Tab "LFG": the same conversations collected while your LFG listing is live, with invites.
-- Click a row to open the conversation. A click also asks Who when the level is unknown.

-- Key binding (Bindings.xml): labels for the Key Bindings panel, and the action itself.
BINDING_HEADER_MESSAGEBOARD = "MessageBoard"
BINDING_NAME_MESSAGEBOARD_TOGGLE = "Open or close the board"
function MessageBoardBinding_Toggle()
	-- the board stays hidden in combat; a focused edit box keeps its keys, so Shift-M still types "M"
	if InCombatLockdown() or GetCurrentKeyBoardFocus() then
		return
	end
	MessageBoardSlash("")
	if MessageBoardFrame:IsShown() then
		-- focus on the next frame: the key that opened the board must not land in the input box
		C_Timer.After(0, function()
			if MessageBoardFrame:IsShown() then
				MessageBoardInput:SetFocus()
			end
		end)
	end
end

-- The slash command exists even if the body fails to load, so the error can be read in-game.
local LOAD_ERROR
SLASH_MESSAGEBOARD1 = "/mb"
SlashCmdList.MESSAGEBOARD = function(msg)
	if LOAD_ERROR then
		print("MessageBoard failed to load:")
		print(LOAD_ERROR)
		return
	end
	MessageBoardSlash(msg)
end

local ok, err = xpcall(function()
local ROW_HEIGHT = 26 -- room for the 22 px invite button and some padding
local LIST_WIDTH = 240
local CHAT_WIDTH = 420
local MAX_LINES = 200   -- lines kept per conversation
local MAX_ENTRIES = 50  -- conversations kept, oldest by last activity dropped first

-- ------------------------------------------------------------------ state
local entries = {}     -- [key] = entry; key = character name or "bn:<accountID>"
local order = {}       -- entries by last activity, newest last
local applicants = {}  -- [lowercase name] = { class, level } from the LFG applicant list
local guild = {}       -- [lowercase name] = { class, level, area } from the guild roster
local selectedByTab = {} -- each tab remembers its selected conversation (nil if untouched this session)
local selected         -- the current tab's selection, kept in sync by SyncSelection
local SyncSelection
local currentTab = 1   -- 1 = Messages, 2 = History, 3 = LFG (last, so hiding it leaves no gap)
local listed = false   -- our LFG listing is live
local hiddenForCombat, pendingShow = false, false
local wasListed = false
local myName           -- our own full name, filled on first use
local debug = false
local THEM = true -- Battle.net lines carry no name: the entry itself is the sender

-- entry = { key, kind = "char" | "bn", name, guid, bnID, class, level, race, area,
--           lines = { { t = epoch, from, text } }, unread, lfg }

local function Debug(...)
	if debug then
		print("|cff69ccf0MessageBoard|r:", ...)
	end
end

local UpdateList, UpdateChat -- defined with the frame below
local function Refresh()
	SyncSelection()
	UpdateList()
	UpdateChat()
end

-- ------------------------------------------------------------------ helpers
local function ClassColor(class, text)
	local color = class and RAID_CLASS_COLORS[class]
	return color and color:WrapTextInColorCode(text) or text
end

-- One key per person: lower-case, spaces and hyphens removed ("Tyrande Whisperwind" and "Tyrande-Whisperwind").
local function Canonical(name)
	name = Ambiguate and Ambiguate(name, "none") or name
	return strlower((name:gsub("[%s%-]", "")))
end

local function FindByLower(name)
	return entries[Canonical(name)]
end

local function NonEmpty(...) -- first non-empty string, else nil (empty strings are "true" in Lua)
	for i = 1, select("#", ...) do
		local v = select(i, ...)
		if type(v) == "string" and v ~= "" then
			return v
		end
	end
end

-- "|Ks24|k" is the client's placeholder for a name it has not resolved yet. It is only valid for the
-- session, so it must never be stored: later it renders as whoever holds that slot.
local function IsKToken(text)
	return type(text) == "string" and text:match("^|K.+|k$") ~= nil
end

local function Touch(e) -- newest activity last
	for i, x in ipairs(order) do
		if x == e then
			tremove(order, i)
			break
		end
	end
	order[#order + 1] = e
end

local function NewEntry(key)
	local e = { key = key, lines = {}, unread = 0 }
	entries[key] = e
	Touch(e)
	while #order > MAX_ENTRIES do -- drop the conversation idle the longest
		entries[tremove(order, 1).key] = nil
	end
	return e
end

local function GetCharEntry(name, guid)
	local e = entries[Canonical(name)] or NewEntry(Canonical(name))
	e.kind = "char"
	if guid then
		e.guid = guid
	end
	-- prefer the display form with a space
	if not e.name or (name:find(" ") and not e.name:find(" ")) then
		e.name = name
	end
	return e
end

local function GetBNEntry(id, name)
	local key = "bn:"..id
	local e = entries[key] or NewEntry(key)
	e.kind, e.bnID = "bn", id
	if IsKToken(e.name) then
		e.name = nil -- a stale placeholder from an older save
	end
	e.name = NonEmpty(e.name, not IsKToken(name) and name)
	return e
end

local function AddLine(e, from, text)
	local firstLine = #e.lines == 0
	e.lines[#e.lines + 1] = { t = time(), from = from, text = text }
	if #e.lines > MAX_LINES then
		tremove(e.lines, 1)
	end
	if e ~= selected then
		e.unread = e.unread + 1
		e.attention = true -- blue row background until selected
	end
	e.active = true -- open on the Messages tab until closed or the next session
	if firstLine and listed then
		e.lfg = true -- a conversation that starts during the listing; existing sessions stay out of the LFG view
		e.lfgEver = true -- keeps the LFG icon after the listing
	end
	Touch(e)
	SaveHistory()
end

local function Clock(t)
	if date("%Y-%m-%d", t) == date("%Y-%m-%d") then
		return date("%H:%M", t)
	end
	return date("%m/%d %H:%M", t)
end

-- ------------------------------------------------------------------ history (per character, saved)
function SaveHistory()
	local saved = {}
	for i, e in ipairs(order) do
		saved[i] = { key = e.key, kind = e.kind, name = e.name, guid = e.guid, bnID = e.bnID,
			class = e.class, level = e.level, race = e.race, area = e.area, lfgEver = e.lfgEver, lines = e.lines }
	end
	MessageBoardCharDB = saved
end

local function LastActivity(e)
	local last = e.lines[#e.lines]
	return last and last.t or 0
end

local function LoadHistory()
	-- a save that came back empty must not cost the history
	local records = MessageBoardCharDB or {}
	local empty = #records == 0
	if empty and MessageBoardCharBackup and #MessageBoardCharBackup > 0 then
		records = MessageBoardCharBackup
		print("MessageBoard: the history file was empty; restored the copy from the previous session.")
	end
	-- the file as it was at login is kept as the copy for this whole session (saved at logout)
	MessageBoardCharBackup = records
	-- build the new list completely, then swap it in, so a failure cannot wipe the live tables
	local newEntries, newOrder = {}, {}
	-- every saved record becomes its own entry first, so duplicates from older saves can be merged
	for _, s in ipairs(records) do
		local e = { key = s.kind == "char" and Canonical(s.name or s.key) or s.key, lines = {}, unread = 0 }
		e.kind, e.name, e.guid, e.bnID = s.kind, s.name, s.guid, s.bnID
		if IsKToken(e.name) then
			e.name = nil
		end
		e.class, e.level, e.race, e.area, e.lfgEver = s.class, s.level, s.race, s.area, s.lfgEver
		local seen = {}
		for _, l in ipairs(s.lines or {}) do
			-- copy the line (never share tables with the saved data); Battle.net senders are the entry itself
			local from = l.from
			if e.kind == "bn" and from then
				from = THEM
			end
			local copy = { t = l.t, from = from, text = l.text, h = true } -- h: drawn gray, above the end-of-history marker
			local id = copy.t.."\0"..tostring(copy.from).."\0"..copy.text
			if not seen[id] then -- older saves could hold the same line several times
				seen[id] = true
				e.lines[#e.lines + 1] = copy
			end
		end
		newOrder[#newOrder + 1] = e
	end
	local merged, kept = {}, {}
	for _, e in ipairs(newOrder) do
		local first = merged[e.key]
		if first then
			local lines, seen = {}, {}
			for _, source in ipairs({ first.lines, e.lines }) do
				for _, l in ipairs(source) do
					local id = l.t.."\0"..tostring(l.from).."\0"..l.text
					if not seen[id] then
						seen[id] = true
						lines[#lines + 1] = l
					end
				end
			end
			table.sort(lines, function(a, b) return a.t < b.t end)
			while #lines > MAX_LINES do tremove(lines, 1) end
			first.lines = lines
			first.class, first.level, first.race, first.area, first.guid = first.class or e.class, first.level or e.level, first.race or e.race, first.area or e.area, first.guid or e.guid
			first.lfgEver = first.lfgEver or e.lfgEver
			if e.name and e.name:find(" ") and not (first.name and first.name:find(" ")) then first.name = e.name end
		else
			merged[e.key] = e
			kept[#kept + 1] = e
		end
	end
	for _, e in ipairs(kept) do
		newEntries[e.key] = e
	end
	table.sort(kept, function(a, b) return LastActivity(a) < LastActivity(b) end) -- oldest first, newest last
	entries, order = newEntries, kept -- the swap: only now do the live tables change
	if empty and #kept > 0 then
		SaveHistory() -- the restored copy becomes the save again
	end
end

local function ForgetAll()
	wipe(entries)
	wipe(order)
	wipe(selectedByTab)
	MessageBoardCharDB = {}
	Select(nil)
end

-- ------------------------------------------------------------------ class, race and level
-- Sources (same as WIM): group unit, LFG applicant list, guild roster, friends list, Battle.net
-- account info, the GUID (class and race only), WIM's data. Who is asked only from a click.
local whoAsked
local whoPanelWasShown = false

local function WhoDone()
	-- The client opens the Who panel for our request, possibly right after this event. Close it again
	-- (now, next frame and a little later) if the user did not have it open.
	local function Hide()
		if LFGParentFrame and LFGParentFrame:IsShown() and not whoPanelWasShown and not InCombatLockdown() then
			HideUIPanel(LFGParentFrame)
		end
	end
	Hide()
	C_Timer.After(0, Hide)
	C_Timer.After(0.5, Hide)
	whoAsked = nil
	if not (LFGParentFrame and LFGParentFrame:IsShown()) then
		C_FriendList.SetWhoToUi(false)
	end
end

local function AskWho(e)
	if not e or e.kind ~= "char" or (e.class and e.level) then
		return
	end
	whoPanelWasShown = LFGParentFrame and LFGParentFrame:IsShown() or false
	C_FriendList.SetWhoToUi(true) -- answers go to the Who data, not the chat frame
	C_FriendList.SendWho("n-"..e.name)
	whoAsked = e
	Debug("Who sent:", e.name)
	C_Timer.After(3, function() -- no answer: restore
		if whoAsked == e then
			WhoDone()
		end
	end)
end

local function OnWhoList()
	for i = 1, C_FriendList.GetNumWhoResults() do
		local info = C_FriendList.GetWhoInfo(i)
		local e = info and info.fullName and FindByLower(info.fullName)
		if e then
			-- classStr is the display name ("Mage"); keep the token from the GUID, else use the Who filename.
			e.class = e.class or info.filename or (RAID_CLASS_COLORS[info.classStr] and info.classStr)
			e.level, e.race, e.area = info.level, info.raceStr, info.area
			Debug("Who matched:", info.fullName, e.class, info.level)
		end
	end
	WhoDone()
end

local function Resolve(e)
	if e.kind == "bn" then
		if e.bnID and C_BattleNet and C_BattleNet.GetAccountInfoByID then
			local account = C_BattleNet.GetAccountInfoByID(e.bnID)
			local game = account and account.gameAccountInfo
			if account then
				e.name = NonEmpty(account.accountName, account.battleTag, e.name)
			end
			if game and game.characterName then
				e.class, e.level, e.race, e.area = game.classFilename or e.class, game.characterLevel or e.level, game.raceName or e.race, game.areaName or e.area
				e.inviteName = game.characterName
			end
		end
		return
	end
	local token = e.guid and UnitTokenFromGUID(e.guid)
	if token and UnitIsPlayer(token) then
		local _, class = UnitClass(token)
		e.class, e.level = class, UnitLevel(token)
		return
	end
	local applicant = applicants[strlower(e.name)]
	if applicant then
		e.class, e.level = applicant.class, applicant.level
		return
	end
	local member = guild[strlower(e.name)]
	if member then
		e.class, e.level, e.area = member.class or e.class, member.level, member.area
		if e.class and e.level then
			return
		end
	end
	local _, friend = C_FriendList.GetFriendInfo(e.name)
	if friend and friend.level and friend.level > 0 then
		e.level, e.area = friend.level, friend.area
	end
	-- Our own name (self-whisper echo arrives without a GUID): read it from the player unit.
	if not myName then
		local name, surname = UnitName("player")
		myName = (NameUtil and NameUtil.GetUnmodifiedUnitFullName and NameUtil.GetUnmodifiedUnitFullName("player"))
			or (surname and (name.." "..surname)) or name
	end
	if strlower((e.name:gsub("[%s%-]", ""))) == strlower((myName:gsub("[%s%-]", ""))) then
		local _, class = UnitClass("player")
		e.class, e.level = class, UnitLevel("player")
		return
	end
	-- Class and race straight from the GUID, the same call Blizzard's chat frame makes for colors.
	if e.guid and GetPlayerInfoByGUID then
		local _, class, race = GetPlayerInfoByGUID(e.guid) -- localizedClass, englishClass, localizedRace (the English name is "Scourge" for Undead)
		if class and class ~= "" then
			e.class, e.race = class, race
			Debug("class from GUID:", e.name, class)
		end
	end
	if e.class and e.level then
		return
	end
	-- WIM may already know more (guild roster, friends). Its class may be a display name; keep the GUID token.
	local wimWindow = WIM and type(windows) == "table" and type(windows.active) == "table"
		and type(windows.active.whisper) == "table" and windows.active.whisper[strlower(e.name)]
	if wimWindow and wimWindow.class and wimWindow.class ~= "" then
		e.class = e.class or (RAID_CLASS_COLORS[wimWindow.class] and wimWindow.class)
		e.level, e.race, e.area = tonumber(wimWindow.level), wimWindow.race, wimWindow.location
		Debug("WIM data:", e.name, wimWindow.class, e.level)
	end
end

local function ResolveAll()
	for _, e in ipairs(order) do
		Resolve(e)
	end
end

local function CacheApplicants()
	wipe(applicants)
	for _, id in ipairs(C_LFGList.GetApplicants() or {}) do
		local first, second = C_LFGList.GetApplicantInfo(id)
		local info = type(first) == "table" and first or second
		for i = 1, info and info.numMembers or 0 do
			local name, class, _, level = C_LFGList.GetApplicantMemberInfo(id, i)
			if name then
				applicants[strlower(name)] = { class = class, level = level }
			end
		end
	end
end

local function CacheGuild()
	wipe(guild)
	if not IsInGuild() then
		return
	end
	for i = 1, GetNumGuildMembers() do
		-- name, rankName, rankIndex, level, classDisplayName, zone, publicNote, officerNote, isOnline, status, classFileName, ...
		local name, _, _, level, _, zone, _, _, _, _, class = GetGuildRosterInfo(i)
		if name then
			guild[strlower(Ambiguate and Ambiguate(name, "none") or name)] = { class = class, level = level, area = zone }
		end
	end
end

local function ActiveListingName()
	local info = C_LFGList.GetActiveEntryInfo()
	local id = info and info.activityIDs and info.activityIDs[1]
	return (id and C_LFGList.GetActivityFullName(id)) or (info and info.name) or "your listing"
end

-- ------------------------------------------------------------------ frame
local frame = CreateFrame("Frame", "MessageBoardFrame", UIParent, "ButtonFrameTemplate") -- stone ring portrait like Blizzard's panels
frame:SetSize(760, 420)
frame:SetPoint("CENTER")
frame:SetMovable(true)
frame:EnableMouse(true)
frame:RegisterForDrag("LeftButton")
frame:SetScript("OnDragStart", frame.StartMoving)
frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
frame:SetClampedToScreen(true)
frame:SetFrameStrata("DIALOG")
frame:SetTitle("MessageBoard")
frame:SetPortraitToAsset("Interface\\LFGFrame\\UI-LFG-PORTRAIT")
frame.Inset:SetPoint("TOPLEFT", 4, -24) -- the template reserves space for a button bar we do not have
frame.Inset:SetPoint("BOTTOMRIGHT", -6, 4)
tinsert(UISpecialFrames, "MessageBoardFrame")

local status = frame:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
status:SetPoint("TOPLEFT", 66, -30) -- right of the portrait
status:SetWidth(LIST_WIDTH)
status:SetJustifyH("LEFT")

local list = CreateFrame("ScrollFrame", "MessageBoardList", frame, "UIPanelScrollFrameTemplate")
list:SetPoint("TOPLEFT", 12, -66) -- below the portrait
list:SetPoint("BOTTOMLEFT", 12, 12)
list:SetWidth(LIST_WIDTH)
local listChild = CreateFrame("Frame", nil, list)
listChild:SetSize(LIST_WIDTH, 1)
list:SetScrollChild(listChild)

local header = frame:CreateFontString(nil, "ARTWORK", "GameFontNormal")
header:SetPoint("TOPLEFT", 288, -30)
header:SetWidth(CHAT_WIDTH)
header:SetJustifyH("LEFT")
local headerInfo = frame:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
headerInfo:SetPoint("TOPLEFT", 288, -48)
headerInfo:SetWidth(CHAT_WIDTH)
headerInfo:SetJustifyH("LEFT")

local chat = CreateFrame("ScrollFrame", "MessageBoardChat", frame, "UIPanelScrollFrameTemplate")
chat:SetPoint("TOPLEFT", 288, -70)
chat:SetPoint("BOTTOMRIGHT", -30, 48)
local chatChild = CreateFrame("Frame", nil, chat)
chatChild:SetSize(CHAT_WIDTH, 1)
chat:SetScrollChild(chatChild)
local chatText = chatChild:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
chatText:SetPoint("TOPLEFT", 0, 0)
chatText:SetWidth(CHAT_WIDTH)
chatText:SetJustifyH("LEFT")
chatText:SetJustifyV("TOP")
-- links in the pane: tooltip on hover, SetItemRef on click (Shift-click re-links into our input box)
local TOOLTIP_LINKS = { item = true, spell = true, enchant = true, quest = true, achievement = true }
chatChild:EnableMouse(true)
chatChild:SetHyperlinksEnabled(true)
chatChild:SetScript("OnHyperlinkEnter", function(self, link)
	if TOOLTIP_LINKS[link:match("^|H([^:]+):")] then
		GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
		GameTooltip:SetHyperlink(link)
		GameTooltip:Show()
	end
end)
chatChild:SetScript("OnHyperlinkLeave", function() GameTooltip:Hide() end)
chatChild:SetScript("OnHyperlinkClick", function(self, link, text, button) SetItemRef(link, text, button, self) end)

local input = CreateFrame("EditBox", "MessageBoardInput", frame, "InputBoxTemplate")
input:SetPoint("BOTTOMLEFT", 288, 14)
input:SetPoint("BOTTOMRIGHT", -14, 14)
input:SetHeight(24)
input:SetAutoFocus(false)
input:SetMaxLetters(255)

-- close the selected conversation: it moves to History until it sees activity again
local closeButton = CreateFrame("Button", nil, frame)
closeButton:SetSize(18, 18)
closeButton:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -34, -30)
closeButton:SetNormalTexture("Interface\\Buttons\\UI-Panel-MinimizeButton-Up")
closeButton:SetPushedTexture("Interface\\Buttons\\UI-Panel-MinimizeButton-Down")
closeButton:SetHighlightTexture("Interface\\Buttons\\UI-Panel-MinimizeButton-Highlight", "ADD")
closeButton:SetScript("OnClick", function() CloseConversation(selected) end)
closeButton:SetScript("OnEnter", function(self)
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:SetText("Close conversation")
	GameTooltip:AddLine("Moves it to the History tab until a new message arrives.", 1, 1, 1, true)
	GameTooltip:Show()
end)
closeButton:SetScript("OnLeave", function() GameTooltip:Hide() end)

-- separator between the list (with its scrollbar) and the chat pane
local divider = frame:CreateTexture(nil, "ARTWORK")
divider:SetTexture("Interface\\BUTTONS\\WHITE8X8")
divider:SetVertexColor(0.45, 0.4, 0.32, 1)
divider:SetPoint("TOPLEFT", 280, -26)
divider:SetPoint("BOTTOMLEFT", 280, 6)
divider:SetWidth(2)

-- tabs under the frame: Messages (everything) and LFG (while listed)
local TABS = { "Messages", "History", "LFG" }
for i, label in ipairs(TABS) do
	local tab = CreateFrame("Button", "MessageBoardFrameTab"..i, frame, "PanelTabButtonTemplate", i)
	tab:SetText(label)
	tab:SetID(i)
	if i == 1 then
		tab:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", 5, 2)
	end
	tab:SetScript("OnClick", function(self) SetTab(self:GetID()) end)
	PanelTemplates_TabResize(tab, 0)
end
local function OnTab(e) -- which tab shows this conversation now
	if e.lfg then
		return 3
	end
	if e.active then
		return 1
	end
	return 2 -- closed, or loaded from the save with no activity this session
end

-- attention on the inactive tab: a blinking blue overlay, cleared when the tab is opened
local flashes = {}
local function StopFlash(index)
	local flash = flashes[index]
	if flash then
		flash.ticker:Cancel()
		flash.overlay:Hide()
		flashes[index] = nil
	end
end
local function StartFlash(index)
	if flashes[index] or index == currentTab then
		return
	end
	local tab = frame.Tabs[index]
	local overlay = tab:CreateTexture(nil, "OVERLAY")
	overlay:SetColorTexture(0.25, 0.5, 1, 0.45)
	overlay:SetAllPoints(tab.Text)
	overlay:Show()
	flashes[index] = { overlay = overlay, ticker = C_Timer.NewTicker(0.5, function()
		overlay:SetShown(not overlay:IsShown())
	end) }
end
local function FlashFor(e) -- the view the message belongs to is not the one shown
	local tab = OnTab(e)
	if tab ~= currentTab then
		StartFlash(tab)
	end
end

local function SetTabCount(count) -- the LFG tab exists only while we lead a listed group
	for i = 1, #TABS do
		frame.Tabs[i]:SetShown(i <= count)
	end
	PanelTemplates_SetNumTabs(frame, count)
end

local rows = {}
local stickList, stickChat = false, false

local function Invite(e)
	if not e then return end
	local name = e.inviteName or e.name
	if not name then
		print("MessageBoard: no World of Warcraft character online for this friend.")
		return
	end
	if not C_PartyInfo.CanInvite() or C_PartyInfo.IsPartyFull() then
		print("MessageBoard: you cannot invite now.")
		return
	end
	C_PartyInfo.InviteUnit(name)
end

local function NewRow(i)
	local row = CreateFrame("Button", nil, listChild)
	row:SetSize(LIST_WIDTH, ROW_HEIGHT)
	row:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_HEIGHT)
	row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
	row.bg = row:CreateTexture(nil, "BACKGROUND")
	row.bg:SetColorTexture(0.25, 0.5, 1, 0.3)
	row.bg:SetAllPoints(row)
	row.bg:Hide()
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(16, 16)
	row.icon:SetPoint("LEFT", 4, 0)
	-- marks a conversation that happened during an LFG listing
	row.lfg = row:CreateTexture(nil, "ARTWORK")
	row.lfg:SetSize(14, 14)
	row.lfg:SetPoint("LEFT", row.icon, "RIGHT", 2, 0)
	row.lfg:SetTexture("Interface\\LFGFrame\\UI-LFG-PORTRAIT")
	row.lfg:SetTexCoord(0.1, 0.9, 0.1, 0.9)
	row.lfg:Hide()
	row.name = row:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
	row.name:SetPoint("LEFT", row.lfg, "RIGHT", 4, 0)
	row.name:SetWidth(112)
	row.name:SetJustifyH("LEFT")
	row.level = row:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
	row.level:SetPoint("RIGHT", -54, 0)
	row.level:SetWidth(28)
	row.level:SetJustifyH("RIGHT")
	row.unread = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	row.unread:SetPoint("RIGHT", -26, 0)
	row.unread:SetWidth(24)
	row.unread:SetJustifyH("RIGHT")
	-- the friends list "Invite to Group" button art
	row.invite = CreateFrame("Button", nil, row)
	row.invite:SetSize(22, 22)
	row.invite:SetPoint("RIGHT", -2, 0)
	row.invite:SetNormalAtlas("friendslist-invitebutton-default-normal")
	row.invite:SetPushedAtlas("friendslist-invitebutton-default-pressed")
	row.invite:SetDisabledAtlas("friendslist-invitebutton-default-disabled")
	row.invite:SetHighlightAtlas("friendslist-invitebutton-highlight", "ADD")
	row.invite:SetScript("OnClick", function(self) Invite(self:GetParent().entry) end)
	row.invite:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(TRAVEL_PASS_INVITE or "Invite to Group")
		GameTooltip:Show()
	end)
	row.invite:SetScript("OnLeave", function() GameTooltip:Hide() end)
	row:SetScript("OnClick", function(self)
		Select(self.entry)
		AskWho(self.entry) -- must run inside the click: the client allows Who only from user input
	end)
	return row
end

local function Visible()
	local shown = {}
	for _, e in ipairs(order) do
		if OnTab(e) == currentTab then
			shown[#shown + 1] = e
		end
	end
	return shown
end

SyncSelection = function()
	local sel = selectedByTab[currentTab]
	if sel and OnTab(sel) ~= currentTab then
		selectedByTab[currentTab], sel = nil, nil -- it left this tab (closed, delisted, moved)
	end
	selected = sel
end

function UpdateList()
	local shown = Visible()
	for i, e in ipairs(shown) do
		local row = rows[i] or NewRow(i)
		rows[i] = row
		row.entry = e
		local coords = e.class and CLASS_ICON_TCOORDS[e.class]
		if coords then
			row.icon:SetTexture("Interface\\TargetingFrame\\UI-Classes-Circles")
			row.icon:SetTexCoord(unpack(coords))
		else
			row.icon:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
			row.icon:SetTexCoord(0, 1, 0, 1)
		end
		row.name:SetText(ClassColor(e.class, e.name or e.key))
		row.level:SetText(e.level or "?")
		row.unread:SetText((e.unread > 0 and e.unread) or "")
		if e == selected then row:LockHighlight() else row:UnlockHighlight() end
		row.bg:SetShown(e.attention and e ~= selected)
		row.lfg:SetShown(e.lfgEver == true)
		row:Show()
	end
	for i = #shown + 1, #rows do
		rows[i]:Hide()
	end
	listChild:SetHeight(math.max(#shown, 1) * ROW_HEIGHT)
	stickList = true -- newest at the bottom: scroll down when the range updates
end

function UpdateChat()
	local e = selected
	closeButton:SetShown(e ~= nil and e.active == true) -- History conversations cannot be closed
	if not e then
		header:SetText("Select a player on the left")
		headerInfo:SetText("")
		chatText:SetText("")
		chatChild:SetHeight(1)
		return
	end
	header:SetText(ClassColor(e.class, e.name or e.key))
	local info = {}
	if e.level then info[#info + 1] = "Level "..e.level end
	if e.race then info[#info + 1] = e.race end
	if e.area then info[#info + 1] = e.area end
	headerInfo:SetText(GRAY_FONT_COLOR:WrapTextInColorCode(table.concat(info, " · ")))
	local lines, lastHistory = {}, 0
	for _, l in ipairs(e.lines) do
		local line
		local from = l.from == THEM and (e.name or e.key) or l.from
		if l.h then -- saved before this session: gray, no class color
			line = GRAY_FONT_COLOR:WrapTextInColorCode("["..Clock(l.t).."] "..(from or "You")..": "..l.text)
		else
			local who = from and ClassColor(e.class, from) or "You"
			line = GRAY_FONT_COLOR:WrapTextInColorCode("["..Clock(l.t).."]").." "..who..": "..l.text
		end
		lines[#lines + 1] = line
		if l.h then
			lastHistory = #lines
		end
	end
	if lastHistory > 0 then
		table.insert(lines, lastHistory + 1, GRAY_FONT_COLOR:WrapTextInColorCode("--- End of conversation history ---"))
	end
	local text = table.concat(lines, "\n")
	if text == chatText:GetText() then
		return
	end
	chatText:SetText(text)
	-- Size only the container. A fixed FontString height makes the client clip growing text ("...").
	chatChild:SetHeight(chatText:GetStringHeight() + 8)
	stickChat = true
end

function Select(e)
	if e and OnTab(e) ~= currentTab then
		SetTab(OnTab(e)) -- a conversation is selected on its own tab
	end
	selectedByTab[currentTab] = e
	selected = e
	if e then
		e.unread = 0
		e.attention = nil
	end
	UpdateList()
	UpdateChat()
end

function CloseConversation(e)
	if not e then return end
	e.active, e.lfg = nil, nil -- to History
	for tab, sel in pairs(selectedByTab) do
		if sel == e then
			selectedByTab[tab] = nil
		end
	end
	-- the list is ordered by last activity, so the last other open one is the most recent
	local shown = Visible()
	Select(shown[#shown])
end

function SetTab(id)
	currentTab = id
	StopFlash(id)
	PanelTemplates_SetTab(frame, id)
	Refresh() -- shows what this tab had selected
end

-- Scroll to the bottom after the range updates. The template handler sets the range first.
local function ScrollToBottom(self, _, yrange)
	self.ScrollBar:SetValue(yrange or 0)
end
list:HookScript("OnScrollRangeChanged", function(self, xr, yr)
	if stickList then stickList = false; ScrollToBottom(self, xr, yr) end
end)
chat:HookScript("OnScrollRangeChanged", function(self, xr, yr)
	if stickChat then stickChat = false; ScrollToBottom(self, xr, yr) end
end)

local function Send(e, text)
	if e.kind == "bn" then
		if e.bnID then
			C_BattleNet.SendWhisper(e.bnID, text)
		end
	else
		C_ChatInfo.SendChatMessage(text, "WHISPER", nil, e.name)
	end
end

input:SetScript("OnEnterPressed", function(self)
	local text = strtrim(self:GetText())
	self:SetText("")
	if text ~= "" and selected then
		Send(selected, text)
	end
end)

-- ------------------------------------------------------------------ events
local function ShowWindow(tab) -- a tab is chosen only when the window was closed
	if tab and not frame:IsShown() then
		SetTab(tab)
	end
	frame:Show()
end

local function ShowLFG() -- a new listing always takes over
	SetTab(3)
	frame:Show()
end

local function UpdateListed()
	local info = C_LFGList.GetActiveEntryInfo()
	-- the listing is ours only while we lead the group (solo, or leader of the party/raid)
	local leading = info and (not IsInGroup() or UnitIsGroupLeader("player")) or false
	if leading then
		status:SetText("Listed: "..ActiveListingName())
		CacheApplicants()
		CacheGuild()
		listed = true
		SetTabCount(3)
		if not wasListed then
			ShowLFG()
		end
	else
		status:SetText(listed and "Not listed" or "Messages")
		if wasListed then
			listed = false
			for _, e in ipairs(order) do
				e.lfg = nil -- the LFG view starts empty with the next listing
			end
			SetTabCount(2)
			if currentTab == 3 then
				SetTab(1)
			end
		end
	end
	wasListed = leading
end

local function OnWhisper(e, from, text)
	Resolve(e) -- fills the display name for Battle.net senders before the line is stored
	AddLine(e, from == THEM and THEM or NonEmpty(from, e.name), text)
	FlashFor(e)
	if InCombatLockdown() then
		pendingShow = true
	else
		ShowWindow(not frame:IsShown() and OnTab(e) or nil)
	end
end

local HANDLERS = {
	CHAT_MSG_WHISPER = function(...)
		local text, sender, _, _, _, _, _, _, _, _, _, guid = ...
		OnWhisper(GetCharEntry(sender, guid), Ambiguate and Ambiguate(sender, "none") or sender, text)
	end,
	CHAT_MSG_WHISPER_INFORM = function(...)
		local text, target = ...
		local e = GetCharEntry(Ambiguate and Ambiguate(target, "none") or target)
		local wasOpen = e.active == true
		AddLine(e, nil, text)
		Resolve(e)
		if not wasOpen then
			Select(e) -- messaging a History conversation opens it on Messages
		end
	end,
	CHAT_MSG_BN_WHISPER = function(...)
		local text, _, _, _, fullName, _, _, _, _, _, _, _, bnID = ...
		OnWhisper(GetBNEntry(bnID, fullName), THEM, text)
	end,
	CHAT_MSG_BN_WHISPER_INFORM = function(...)
		local text, _, _, _, fullName, _, _, _, _, _, _, _, bnID = ...
		local e = GetBNEntry(bnID, fullName)
		local wasOpen = e.active == true
		Resolve(e)
		AddLine(e, nil, text)
		if not wasOpen then
			Select(e)
		end
	end,
	WHO_LIST_UPDATE = OnWhoList,
	LFG_LIST_APPLICANT_LIST_UPDATED = function() CacheApplicants(); ResolveAll() end,
	GUILD_ROSTER_UPDATE = function() CacheGuild(); ResolveAll() end,
	BN_INFO_CHANGED = function() ResolveAll(); SaveHistory() end,
	FRIENDLIST_UPDATE = function() ResolveAll(); SaveHistory() end,
	GROUP_ROSTER_UPDATE = ResolveAll,
	PLAYER_ENTERING_WORLD = function()
		LoadHistory()
		UpdateListed()
		MinimapPosition() -- on a cold start the minimap has no size when the addon loads
	end,
	LFG_LIST_ACTIVE_ENTRY_UPDATE = UpdateListed,
	LFG_LIST_JOINED_GROUP = UpdateListed,
	LFG_LIST_ENTRY_EXPIRED_TIMEOUT = UpdateListed,
	LFG_LIST_ENTRY_EXPIRED_TOO_MANY_PLAYERS = UpdateListed,
	LFG_GROUP_DELISTED_LEADERSHIP_CHANGE = UpdateListed,
	PARTY_LEADER_CHANGED = UpdateListed,
	PLAYER_LEAVING_WORLD = SaveHistory,
	PLAYER_REGEN_DISABLED = function()
		-- keep the view clear in combat
		if frame:IsShown() then
			hiddenForCombat = true
			frame:Hide()
		end
	end,
	PLAYER_REGEN_ENABLED = function()
		if hiddenForCombat or pendingShow then
			hiddenForCombat, pendingShow = false, false
			frame:Show()
		end
	end,
	ADDON_ACTION_BLOCKED = function(addon, func)
		Debug("blocked:", addon, func)
	end,
}

frame:SetScript("OnEvent", function(_, event, ...)
	HANDLERS[event](...)
	Refresh()
end)
for event in pairs(HANDLERS) do
	frame:RegisterEvent(event)
end

-- ------------------------------------------------------------------ minimap button (draggable, position saved per account)
MessageBoardDB = MessageBoardDB or {}
local minimap = CreateFrame("Button", "MessageBoardMinimapButton", Minimap)
minimap:SetFrameLevel(8)
minimap:SetSize(31, 31)
minimap:RegisterForClicks("AnyUp")
minimap:RegisterForDrag("LeftButton")
minimap:SetHighlightTexture(136477) -- Interface\Minimap\UI-Minimap-ZoomButton-Highlight
local border = minimap:CreateTexture(nil, "OVERLAY")
border:SetSize(53, 53)
border:SetTexture(136476) -- Interface\Minimap\MiniMap-TrackingBorder
border:SetPoint("TOPLEFT")
local minimapIcon = minimap:CreateTexture(nil, "BACKGROUND")
minimapIcon:SetSize(20, 20)
minimapIcon:SetTexture("Interface\\LFGFrame\\UI-LFG-PORTRAIT")
minimapIcon:SetTexCoord(0.1, 0.9, 0.1, 0.9)
minimapIcon:SetPoint("TOPLEFT", 7, -5)

function MinimapPosition() -- global: also called from the PLAYER_ENTERING_WORLD handler above
	local radius = Minimap:GetWidth() / 2 + 8
	local angle = math.rad(MessageBoardDB.minimapAngle or 225)
	minimap:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end
MinimapPosition()

local atan2 = math.atan2 or function(y, x) -- Lua 5.1 has atan2; keep a fallback
	if x > 0 then return math.atan(y / x) end
	if x < 0 then return math.atan(y / x) + math.pi end
	return y > 0 and math.pi / 2 or -math.pi / 2
end
minimap:SetScript("OnDragStart", function(self)
	self:LockHighlight()
	self:SetScript("OnUpdate", function()
		local mx, my = Minimap:GetCenter()
		local px, py = GetCursorPosition()
		local scale = Minimap:GetEffectiveScale()
		MessageBoardDB.minimapAngle = math.deg(atan2(py / scale - my, px / scale - mx)) % 360
		MinimapPosition()
	end)
end)
minimap:SetScript("OnDragStop", function(self)
	self:UnlockHighlight()
	self:SetScript("OnUpdate", nil)
end)
minimap:SetScript("OnClick", function()
	if frame:IsShown() then frame:Hide() else frame:Show() end
end)
minimap:SetScript("OnEnter", function(self)
	GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
	GameTooltip:SetText("MessageBoard")
	GameTooltip:AddLine("Click: open or close. Drag: move.", 1, 1, 1, true)
	GameTooltip:Show()
end)
minimap:SetScript("OnLeave", function() GameTooltip:Hide() end)

-- ------------------------------------------------------------------ /r from the Blizzard chat box: reply from our own box
-- The edit box handles "/r" in ProcessChatType (index "REPLY"), on Enter and on the space after it.
-- We take the message over: the board opens on the reply target with the message in our input box,
-- and the Blizzard box sends nothing.
-- The client copies mixin methods onto each frame when it creates the frame, so a change to the mixin
-- never reaches a live edit box. Hook each edit box itself when it is first activated (as WIM does).
local function TakeReply(editBox, msg) -- true when the reply is ours
	local target, chatType = ChatFrameUtil.GetLastTellTarget()
	local e
	if chatType == "BN_WHISPER" then
		local id = target and BNet_GetBNetIDAccount and BNet_GetBNetIDAccount(target)
		e = id and GetBNEntry(id)
	elseif target then
		e = GetCharEntry(target)
	end
	if not e then
		return false
	end
	editBox:SetText("")
	editBox:ClearChat()
	Resolve(e)
	if not IsKToken(target) then
		e.name = e.name or target
	end
	e.active = true -- replying opens the conversation on Messages
	Select(e)
	ShowWindow(1)
	input:SetText(strtrim(msg))
	input:SetFocus()
	return true
end
if ChatFrameUtil and ChatFrameUtil.ActivateChat then
	hooksecurefunc(ChatFrameUtil, "ActivateChat", function(editBox)
		if editBox.MessageBoardReplyHooked or not editBox.ProcessChatType then
			return
		end
		editBox.MessageBoardReplyHooked = true
		local OriginalProcessChatType = editBox.ProcessChatType
		editBox.ProcessChatType = function(self, msg, index, send)
			if index == "REPLY" and TakeReply(self, msg) then
				return true -- the Blizzard box is cleared, so SendText sends nothing
			end
			return OriginalProcessChatType(self, msg, index, send)
		end
	end)
end

-- ------------------------------------------------------------------ item links: Shift-click with our input box focused
-- Every Shift-click on an item, spell or achievement goes through ChatFrameUtil.InsertLink. It knows
-- the Blizzard edit boxes only, so ours takes the link first when it has the keyboard.
if ChatFrameUtil and ChatFrameUtil.InsertLink then
	local OriginalInsertLink = ChatFrameUtil.InsertLink
	ChatFrameUtil.InsertLink = function(text, ...)
		if text and input:HasFocus() then
			input:Insert(text)
			return true
		end
		return OriginalInsertLink(text, ...)
	end
end

function MessageBoardSlash(msg)
	msg = strtrim(msg):lower()
	if msg == "reset" then
		ForgetAll()
		print("MessageBoard: history cleared.")
	elseif msg == "debug" then
		debug = not debug
		print("MessageBoard: debug "..(debug and "on" or "off"))
	elseif frame:IsShown() then
		frame:Hide()
	else
		frame:Show()
	end
end

SetTabCount(2) -- sets frame.numTabs; PanelTemplates_SetTab loops over it
PanelTemplates_SetTab(frame, 1)
frame:Hide()
Refresh()

end, debugstack)
if not ok then
	LOAD_ERROR = err
	print("MessageBoard failed to load: /mb shows the error.")
end
