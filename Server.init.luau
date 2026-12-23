local Terrain = workspace:WaitForChild("Terrain")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Zstd = require(assert(ReplicatedStorage:FindFirstChild("Zstd"), "Zstd must be in ReplicatedStorage"))
local part = assert(workspace:FindFirstChild("TerrainRegion"), "needs a terrain region part in both versions")

local CHUNK_INCREMENT = 64
local CHUNK_SIZE = CHUNK_INCREMENT / 4
local CHUNK_OFFSET = Vector3.new(CHUNK_INCREMENT, CHUNK_INCREMENT, CHUNK_INCREMENT)
local SPLIT_SIZE = 20000
local LINE_LIMIT = 2000
local FOLDER_NAME = "TerrainData"

local WaterMaterial = {
	Enum.Material.Air,
	Enum.Material.Asphalt,
	Enum.Material.Basalt,
	Enum.Material.Brick,
	Enum.Material.Cobblestone,
	Enum.Material.Concrete,
	Enum.Material.CrackedLava,
	Enum.Material.Glacier,
	Enum.Material.Grass,
	Enum.Material.Ground,
	Enum.Material.Ice,
	Enum.Material.LeafyGrass,
	Enum.Material.Limestone,
	Enum.Material.Mud,
	Enum.Material.Pavement,
	Enum.Material.Rock,
	Enum.Material.Salt,
	Enum.Material.Sand,
	Enum.Material.Sandstone,
	Enum.Material.Slate,
	Enum.Material.Snow,
	Enum.Material.Water,
	Enum.Material.WoodPlanks,
}

local WaterCache = {}
for index, material in ipairs(WaterMaterial) do
	WaterCache[material] = index
end

local W = WaterCache[Enum.Material.Water]
local AIR = WaterCache[Enum.Material.Air]

local function getBoundingBox(p)
	local x, y, z, r00, r01, r02, r10, r11, r12, r20, r21, r22 = p.CFrame:GetComponents()
	local hx = p.Size.X * 0.5
	local hy = p.Size.Y * 0.5
	local hz = p.Size.Z * 0.5
	local ex = math.abs(r00) * hx + math.abs(r01) * hy + math.abs(r02) * hz
	local ey = math.abs(r10) * hx + math.abs(r11) * hy + math.abs(r12) * hz
	local ez = math.abs(r20) * hx + math.abs(r21) * hy + math.abs(r22) * hz
	local halfSize = Vector3.new(ex, ey, ez)
	local pos = Vector3.new(x, y, z)
	local reg = Region3.new(pos - halfSize, pos + halfSize):ExpandToGrid(4)
	return reg.CFrame.p - reg.Size * 0.5, reg.CFrame.p + reg.Size * 0.5
end

local function grid(p, i, j, k)
	if not p[i] then return 0 end
	if not p[i][j] then return 0 end
	if not p[i][j][k] then return 0 end
	return p[i][j][k]
end

local function save(p)
	local EncodingService = game:GetService("EncodingService")

	local min, max = getBoundingBox(p)
	local palette = { AIR }
	local paletteMap = { [AIR] = 0 }
	local chunkPayloads = {}

	local function getPaletteIndex(matId)
		local idx = paletteMap[matId]
		if idx then return idx end
		idx = #palette
		palette[idx + 1] = matId
		paletteMap[matId] = idx
		return idx
	end

	for i = min.X, max.X, CHUNK_INCREMENT do
		for j = min.Y, max.Y, CHUNK_INCREMENT do
			for k = min.Z, max.Z, CHUNK_INCREMENT do
				local chunk = Vector3.new(i, j, k)
				local v = Terrain:ReadVoxelChannels(
					Region3.new(chunk, chunk + CHUNK_OFFSET), 4,
					{ "SolidOccupancy", "LiquidOccupancy", "SolidMaterial", "SolidMaterialIndex" }
				)

				local isEmpty = true
				local data = buffer.create(CHUNK_SIZE * CHUNK_SIZE * CHUNK_SIZE)
				local id = 0

				for y = 1, CHUNK_SIZE do
					for x = 1, CHUNK_SIZE do
						for z = 1, CHUNK_SIZE do
							local mat = WaterCache[grid(v.SolidMaterial, x, y, z)] or AIR
							local occ = grid(v.SolidOccupancy, x, y, z)
							if grid(v.LiquidOccupancy, x, y, z) > 0.5 then
								mat = W
								occ = grid(v.LiquidOccupancy, x, y, z)
							end
							if mat == AIR then
								occ = 0
							else
								isEmpty = false
							end

							local pIdx = getPaletteIndex(mat)
							local inc = math.clamp(math.floor(occ * 3 + 0.5), 0, 3)
							buffer.writeu8(data, id, inc + pIdx * 4)
							id = id + 1
						end
					end
				end

				if isEmpty then
					table.insert(chunkPayloads, "\0\0")
				else
					local compressedChunk = EncodingService:CompressBuffer(
						data,
						Enum.CompressionAlgorithm.Zstd,
						22
					)
					local cLen = buffer.len(compressedChunk)
					local lenHeader = buffer.create(2)
					buffer.writeu16(lenHeader, 0, cLen)
					table.insert(chunkPayloads, buffer.tostring(lenHeader))
					table.insert(chunkPayloads, buffer.tostring(compressedChunk))
				end
			end
		end
	end

	local header = buffer.create(1 + #palette)
	buffer.writeu8(header, 0, #palette)
	for i = 1, #palette do
		buffer.writeu8(header, i, palette[i])
	end

	return buffer.fromstring(buffer.tostring(header) .. table.concat(chunkPayloads))
end

local function saveToModules(streamBuffer)
	local ScriptEditorService = game:GetService("ScriptEditorService")
	local oldFolder = ReplicatedStorage:FindFirstChild(FOLDER_NAME)
	if oldFolder then
		oldFolder:Destroy()
	end

	local folder = Instance.new("Folder")
	folder.Name = FOLDER_NAME
	folder.Parent = ReplicatedStorage

	local totalLen = buffer.len(streamBuffer)
	local prefix = "return {"
	local suffix = "}"
	local maxBodyLen = SPLIT_SIZE - #prefix - #suffix

	local index = 1
	local current = {}
	local currentLen = 0
	local lineLen = #prefix

	local function flush()
		if #current == 0 then return end
		local source = prefix .. table.concat(current) .. suffix
		local mod = Instance.new("ModuleScript")
		mod.Name = tostring(index)
		mod.Parent = folder

		ScriptEditorService:UpdateSourceAsync(mod, function()
			return source
		end)

		index = index + 1
		table.clear(current)
		currentLen = 0
		lineLen = #prefix
	end

	local function pushHex(n)
		local hexStr = string.format("0x%x", n)
		local sep = ""
		local newLineLen = lineLen + #hexStr

		if #current > 0 then
			if lineLen + 1 + #hexStr + #suffix > LINE_LIMIT then
				sep = ",\n"
				newLineLen = #hexStr
			else
				sep = ","
				newLineLen = lineLen + 1 + #hexStr
			end
		end

		local addedLen = #sep + #hexStr
		if currentLen + addedLen > maxBodyLen then
			flush()
			sep = ""
			addedLen = #hexStr
			newLineLen = #prefix + #hexStr
		end

		if sep ~= "" then
			current[#current + 1] = sep
		end
		current[#current + 1] = hexStr
		currentLen = currentLen + addedLen
		lineLen = newLineLen
	end

	pushHex(totalLen)

	for i = 0, totalLen - 1, 6 do
		local val = 0
		local mult = 1
		for j = 0, 5 do
			local b = (i + j < totalLen) and buffer.readu8(streamBuffer, i + j) or 0
			val = val + b * mult
			mult = mult * 256
		end
		pushHex(val)
	end

	flush()
end

local function unpackU48(packed)
	local totalLen = packed[1]
	local bytes = {}
	local out = 1

	for i = 2, #packed do
		local v = packed[i]
		for _ = 1, 6 do
			if out > totalLen then
				return bytes
			end
			bytes[out] = v % 256
			v = math.floor(v / 256)
			out = out + 1
		end
	end

	return bytes
end

local function load(targetPart, streamBytes)
	local min, max = getBoundingBox(targetPart)

	local paletteCount = streamBytes[1]
	local palette = {}
	for i = 0, paletteCount - 1 do
		palette[i] = WaterMaterial[streamBytes[2 + i]]
	end
	local cursor = 2 + paletteCount

	local materials = {}
	local occupancy = {}
	for x = 1, CHUNK_SIZE do
		materials[x] = {}
		occupancy[x] = {}
		for y = 1, CHUNK_SIZE do
			materials[x][y] = {}
			occupancy[x][y] = {}
		end
	end

	local chunkBytes = {}

	for i = min.X, max.X, CHUNK_INCREMENT do
		for j = min.Y, max.Y, CHUNK_INCREMENT do
			for k = min.Z, max.Z, CHUNK_INCREMENT do
				local lo = streamBytes[cursor] or 0
				local hi = streamBytes[cursor + 1] or 0
				cursor = cursor + 2

				local cLen = lo + hi * 256
				if cLen > 0 then
					for b = 1, cLen do
						chunkBytes[b] = streamBytes[cursor + b - 1]
					end
					
					for b = cLen + 1, #chunkBytes do
						chunkBytes[b] = nil
					end
					cursor = cursor + cLen

					local result = Zstd.decompress(chunkBytes)
					local id = 1

					for y = 1, CHUNK_SIZE do
						for x = 1, CHUNK_SIZE do
							for z = 1, CHUNK_SIZE do
								local data = result[id]
								materials[x][y][z] = palette[math.floor(data / 4)] or Enum.Material.Air
								occupancy[x][y][z] = (data % 4) / 3
								id = id + 1
							end
						end
					end

					Terrain:WriteVoxels(
						Region3.new(Vector3.new(i, j, k), Vector3.new(i, j, k) + CHUNK_OFFSET),
						4,
						materials,
						occupancy
					)

					wait()
				end
			end
		end
	end
end

local function loadFromModules(targetPart)
	local folder = ReplicatedStorage:FindFirstChild(FOLDER_NAME)
	if not folder then
		warn("No folder found: ReplicatedStorage." .. FOLDER_NAME)
		return
	end

	local packed = {}
	local modIndex = 1
	while true do
		local mod = folder:FindFirstChild(tostring(modIndex))
		if not mod then break end
		local chunk = require(mod)
		for i = 1, #chunk do
			packed[#packed + 1] = chunk[i]
		end
		modIndex = modIndex + 1
	end

	local bytes = unpackU48(packed)
	load(targetPart, bytes)
end

if not RunService:IsRunning() then
	local streamBuffer = save(part)
	saveToModules(streamBuffer)
else
	loadFromModules(part)
end
