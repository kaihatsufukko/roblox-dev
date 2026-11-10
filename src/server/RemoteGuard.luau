--!strict
-- Remote ごとのレート制限（docs/game-spec.md §11）と、拒否ログのまとめ出し。
-- トークンバケット（毎秒 N 回分たまり、最大 N 回分）で数え、足りない呼び出しは黙って捨てる
-- （例: ThrowRelease / ThrowChargeStart は 1人1秒10回まで。1秒の区切りをまたいで2倍通ることはない）。
-- 引数の型チェックは各ハンドラ側で行う（ここでは数だけ見る）。
-- 拒否は 1件ずつ warn せず、ReportInterval 秒ごとに「プレイヤー・理由ごとの件数」を 1行にまとめて warn する。

local Players = game:GetService("Players")

local RemoteGuard = {}

local ReportInterval = 10

type Bucket = { tokens: number, updatedAt: number }

local buckets: { [Player]: { [string]: Bucket } } = {}
-- 拒否件数（"プレイヤー名 key:理由" -> 件数）。まとめ出しで空にする
local rejectCounts: { [string]: number } = {}
local rejectPending = false

-- この呼び出しを通してよいか
function RemoteGuard.allow(player: Player, key: string, perSecond: number): boolean
	if player.Parent ~= Players then
		return false -- 退出後の遅れて届いた呼び出し（状態を作り直さない）
	end
	local now = os.clock()
	local byKey = buckets[player]
	if not byKey then
		byKey = {}
		buckets[player] = byKey
	end
	local bucket = byKey[key]
	if not bucket then
		bucket = { tokens = perSecond, updatedAt = now }
		byKey[key] = bucket
	else
		-- トークンバケット: 毎秒 perSecond 回分たまり、最大 perSecond 回分
		bucket.tokens = math.min(perSecond, bucket.tokens + (now - bucket.updatedAt) * perSecond)
		bucket.updatedAt = now
	end
	if bucket.tokens < 1 then
		RemoteGuard.reject(player, key, "rate_limit")
		return false
	end
	bucket.tokens -= 1
	return true
end

-- 拒否を記録（まとめて warn する）
function RemoteGuard.reject(player: Player, key: string, reason: string)
	local k = `{player.Name}({player.UserId}) {key}:{reason}`
	rejectCounts[k] = (rejectCounts[k] or 0) + 1
	rejectPending = true
end

-- たまった拒否を 1行にまとめて warn し、件数を空にする
function RemoteGuard.flush()
	if not rejectPending then
		return
	end
	local parts = {}
	for k, n in rejectCounts do
		table.insert(parts, `{k} ×{n}`)
	end
	table.sort(parts)
	rejectCounts = {}
	rejectPending = false
	warn(`[RemoteGuard] 直近{ReportInterval}秒の拒否: {table.concat(parts, ", ")}`)
end

-- remote.OnServerEvent にレート制限つきでつなぐ
function RemoteGuard.connect(remote: RemoteEvent, perSecond: number, handler: (Player, ...any) -> ())
	local key = remote.Name
	remote.OnServerEvent:Connect(function(player: Player, ...)
		if not RemoteGuard.allow(player, key, perSecond) then
			return
		end
		handler(player, ...)
	end)
end

function RemoteGuard.start()
	Players.PlayerRemoving:Connect(function(player)
		buckets[player] = nil
	end)
	task.spawn(function()
		while true do
			task.wait(ReportInterval)
			RemoteGuard.flush()
		end
	end)
end

return RemoteGuard
