-- General
Core = {}
Render = {}
Config = {}
Enums = {}
GameState = {}

--User Interface
UICore = {}
UILayout = {}
UIComponent = {}

-- Application
AppInit = {}
AppEventLoop = {}
EventTunnels = {}
-- Tunnel id -> "Subscriber:Event", for the subscriber profile (Shared/Tools/SubscriberProfile.lua).
EventTunnelNames = {}
-- Tunnel id -> the table that subscribed it (its context), when it has one.
EventTunnelOwners = setmetatable({}, { __mode = "v" })
AppClose = {}
LimitTheoryRedux = {}
