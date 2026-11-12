--!strict
-- 監査【低】2件: 窓のリサイズで作り直す判定 / 入力の種類を変わったその場で覚える

local H = require("./harness")
local ShopLayout = require("../src/shared/ShopLayout")
local TutorialLogic = require("../src/shared/TutorialLogic")

return function()
	local check = H.check

	print("ShopLayout.needsRelayout")
	local g = ShopLayout.geometry(1280, 720)
	check("same size -> no relayout", not ShopLayout.needsRelayout(g, ShopLayout.geometry(1280, 720)))
	check("portrait flip -> relayout", ShopLayout.needsRelayout(g, ShopLayout.geometry(720, 1280)))
	check("short flip -> relayout", ShopLayout.needsRelayout(g, ShopLayout.geometry(1280, 360)))
	local w = ShopLayout.geometry(1600, 900)
	check("width change matching card width -> consistent", ShopLayout.needsRelayout(g, w) == (math.abs(w.cardInnerWidth - g.cardInnerWidth) > 1 or w.short ~= g.short or w.portrait ~= g.portrait))

	print("TutorialLogic.rememberInputKind")
	local kind = TutorialLogic.rememberInputKind("Gamepad1", nil)
	check("gamepad remembered", kind == "Gamepad")
	kind = TutorialLogic.rememberInputKind("Focus", kind)
	check("Focus keeps Gamepad", kind == "Gamepad")
	check("inputKind after Focus stays Gamepad", TutorialLogic.inputKind("Focus", false, true, true, kind) == "Gamepad")
	check("None keeps previous", TutorialLogic.rememberInputKind("None", "Touch") == "Touch")
	check("keyboard overrides", TutorialLogic.rememberInputKind("Keyboard", "Gamepad") == "Pc")
	check("nothing yet -> nil", TutorialLogic.rememberInputKind("Focus", nil) == nil)
	check("non-string keeps previous", TutorialLogic.rememberInputKind(5, "Pc") == "Pc")
end
