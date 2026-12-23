-- wasm->lua https://github.com/101arrowz/fzstd

local pow2 = {}
for i = 0, 32 do
	pow2[i] = 2 ^ i
end

local function band(a, b)
	local r, p = 0, 1
	if a < 0 then a = a + 4294967296 end
	if b < 0 then b = b + 4294967296 end
	a = a % 4294967296
	b = b % 4294967296
	while a > 0 and b > 0 do
		local ra = a % 2
		local rb = b % 2
		if ra == 1 and rb == 1 then
			r = r + p
		end
		a = (a - ra) / 2
		b = (b - rb) / 2
		p = p * 2
	end
	return r
end

local function bor(a, b)
	local r, p = 0, 1
	if a < 0 then a = a + 4294967296 end
	if b < 0 then b = b + 4294967296 end
	a = a % 4294967296
	b = b % 4294967296
	while a > 0 or b > 0 do
		local ra = a % 2
		local rb = b % 2
		if ra == 1 or rb == 1 then
			r = r + p
		end
		a = (a - ra) / 2
		b = (b - rb) / 2
		p = p * 2
	end
	return r
end

local function lshift(a, b)
	return (a * pow2[b]) % 4294967296
end

local function rshift(a, b)
	if a < 0 then a = a + 4294967296 end
	return math.floor((a % 4294967296) / pow2[b])
end

local function blen(v)
	if v._base then
		return v._len
	end
	return #v
end

local function bget(v, i)
	if v._base then
		return v._base[v._off + i + 1] or 0
	end
	return v[i + 1] or 0
end

local function bset(v, i, val)
	if v._base then
		v._base[v._off + i + 1] = val
	else
		v[i + 1] = val
	end
end

local function subarray(v, s, e)
	local base = v._base or v
	local off = v._off or 0
	local len = v._base and v._len or #v
	if s == nil or s < 0 then s = 0 end
	if e == nil or e > len then e = len end
	if e < s then e = s end
	return { _base = base, _off = off + s, _len = e - s }
end

local function slc(v, s, e)
	local len = blen(v)
	if s == nil or s < 0 then s = 0 end
	if e == nil or e > len then e = len end
	local n = {}
	local j = 1
	for i = s, e - 1 do
		n[j] = bget(v, i)
		j = j + 1
	end
	return n
end

local function fill(v, n, s, e)
	local len = blen(v)
	if s == nil or s < 0 then s = 0 end
	if e == nil or e > len then e = len end
	for i = s, e - 1 do
		bset(v, i, n)
	end
	return v
end

local function cpw(v, t, s, e)
	local len = blen(v)
	if s == nil or s < 0 then s = 0 end
	if e == nil or e > len then e = len end
	local ti = t
	for i = s, e - 1 do
		bset(v, ti, bget(v, i))
		ti = ti + 1
	end
end

local function bcopy(dst, src, dst_off)
	dst_off = dst_off or 0
	local slen = blen(src)
	for i = 0, slen - 1 do
		bset(dst, dst_off + i, bget(src, i))
	end
end

local function new_zeros(n)
	local t = {}
	for i = 1, n do
		t[i] = 0
	end
	return t
end

local ZstdErrorCode = {
	InvalidData = 0,
	WindowSizeTooLarge = 1,
	InvalidBlockType = 2,
	FSEAccuracyTooHigh = 3,
	DistanceTooFarBack = 4,
	UnexpectedEOF = 5
}

local ec = {
	[0] = "invalid zstd data",
	[1] = "window size too large (>2046MB)",
	[2] = "invalid block type",
	[3] = "FSE accuracy too high",
	[4] = "match distance too far back",
	[5] = "unexpected EOF"
}

local function err(ind, msg, nt)
	local e = { message = msg or ec[ind], code = ind }
	if not nt then
		error(e.message)
	end
	return e
end

local function rb(d, b, n)
	local o = 0
	for i = 0, n - 1 do
		o = bor(o, lshift(bget(d, b + i), i * 8))
	end
	return o
end

local function b4(d, b)
	return bor(
		bor(bget(d, b), lshift(bget(d, b + 1), 8)),
		bor(lshift(bget(d, b + 2), 16), lshift(bget(d, b + 3), 24))
	)
end

local function rzfh(dat, w)
	local n3 = bor(bget(dat, 0), bor(lshift(bget(dat, 1), 8), lshift(bget(dat, 2), 16)))
	if n3 == 0x2FB528 and bget(dat, 3) == 253 then
		local flg = bget(dat, 4)
		local ss = band(rshift(flg, 5), 1)
		local cc = band(rshift(flg, 2), 1)
		local df = band(flg, 3)
		local fcf = rshift(flg, 6)
		if band(flg, 8) ~= 0 then err(0) end
		local bt = 6 - ss
		local db = (df == 3) and 4 or df
		local di = rb(dat, bt, db)
		bt = bt + db
		local fsb = (fcf ~= 0) and pow2[fcf] or ss
		local fss = rb(dat, bt, fsb) + ((fcf == 1) and 256 or 0)
		local ws = fss
		if ss == 0 then
			local wb = pow2[10 + rshift(bget(dat, 5), 3)]
			ws = wb + math.floor(wb / 8) * band(bget(dat, 5), 7)
		end
		if ws > 2145386496 then err(1) end
		local wsize
		if w == 1 then
			wsize = (fss ~= 0) and fss or ws
		elseif w then
			wsize = 0
		else
			wsize = ws
		end
		local wbuf
		if w and w ~= 1 then
			wbuf = w
		else
			wbuf = new_zeros(wsize)
		end
		return {
			b = bt + fsb,
			y = 0,
			l = 0,
			d = di,
			w = wbuf,
			e = ws,
			o = { [0] = 1, [1] = 4, [2] = 8 },
			u = fss,
			c = cc,
			m = math.min(131072, ws)
		}
	elseif bor(rshift(n3, 4), lshift(bget(dat, 3), 20)) == 0x184D2A5 then
		return b4(dat, 4) + 8
	end
	err(0)
end

local function msb(val)
	local bits = 0
	while pow2[bits] <= val do
		bits = bits + 1
	end
	return bits - 1
end

local function rfse(dat, bt, mal)
	local tpos = bt * 8 + 4
	local al = band(bget(dat, bt), 15) + 5
	if al > mal then err(3) end
	local sz = pow2[al]
	local probs = sz
	local sym = -1
	local re = -1
	local ht = sz
	local freq = {}
	local dstate = {}
	for k = 0, 255 do
		freq[k] = 0
		dstate[k] = 0
	end
	local nstate = {}
	local syms = {}
	local nbits = {}
	for k = 0, sz - 1 do
		nstate[k] = 0
		syms[k] = 0
		nbits[k] = 0
	end
	while sym < 255 and probs > 0 do
		local bits = msb(probs + 1)
		local cbt = math.floor(tpos / 8)
		local msk = pow2[bits + 1] - 1
		local raw = bor(bget(dat, cbt), bor(lshift(bget(dat, cbt + 1), 8), lshift(bget(dat, cbt + 2), 16)))
		local val = band(rshift(raw, tpos % 8), msk)
		local msk1fb = pow2[bits] - 1
		local msv = msk - probs - 1
		local sval = band(val, msk1fb)
		if sval < msv then
			tpos = tpos + bits
			val = sval
		else
			tpos = tpos + bits + 1
			if val > msk1fb then
				val = val - msv
			end
		end
		sym = sym + 1
		val = val - 1
		freq[sym] = val
		if val == -1 then
			probs = probs + val
			ht = ht - 1
			syms[ht] = sym
		else
			probs = probs - val
		end
		if val == 0 then
			repeat
				local rbt = math.floor(tpos / 8)
				local rraw = bor(bget(dat, rbt), lshift(bget(dat, rbt + 1), 8))
				re = band(rshift(rraw, tpos % 8), 3)
				tpos = tpos + 2
				sym = sym + re
			until re ~= 3
		end
	end
	if sym > 255 or probs ~= 0 then err(0) end
	local sympos = 0
	local sstep = math.floor(sz / 2) + math.floor(sz / 8) + 3
	local smask = sz - 1
	for s = 0, sym do
		local sf = freq[s]
		if sf < 1 then
			dstate[s] = -sf
		else
			dstate[s] = sf
			for _ = 0, sf - 1 do
				syms[sympos] = s
				repeat
					sympos = band(sympos + sstep, smask)
				until sympos < ht
			end
		end
	end
	if sympos ~= 0 then err(0) end
	for i = 0, sz - 1 do
		local s = syms[i]
		local ns = dstate[s]
		dstate[s] = ns + 1
		local nb = al - msb(ns)
		nbits[i] = nb
		nstate[i] = ns * pow2[nb] - sz
	end
	return math.floor((tpos + 7) / 8), {
		b = al,
		s = syms,
		n = nbits,
		t = nstate
	}
end

local function rhu(dat, bt)
	local i = 0
	local wc = -1
	local hw = {}
	local rc = {}
	local ri = {}
	for k = 0, 255 do hw[k] = 0 end
	for k = 0, 12 do rc[k] = 0 ri[k] = 0 end
	local hb = bget(dat, bt)
	if hb < 128 then
		local ebt, fdt = rfse(dat, bt + 1, 6)
		bt = bt + hb
		local epos = ebt * 8
		local lb = bget(dat, bt)
		if lb == 0 then err(0, "rhu: lb == 0") end
		local st1, st2 = 0, 0
		local btr1 = fdt.b
		local btr2 = btr1
		local mask = pow2[fdt.b] - 1
		bt = bt + 1
		local fpos = bt * 8 - 8 + msb(lb)
		while true do
			fpos = fpos - btr1
			if fpos < epos then break end
			local cbt = math.floor(fpos / 8)
			local v1 = bor(bget(dat, cbt), lshift(bget(dat, cbt + 1), 8))
			st1 = band(st1 + band(rshift(v1, fpos % 8), pow2[btr1] - 1), mask)
			wc = wc + 1
			hw[wc] = fdt.s[st1] or 0
			fpos = fpos - btr2
			if fpos < epos then break end
			cbt = math.floor(fpos / 8)
			local v2 = bor(bget(dat, cbt), lshift(bget(dat, cbt + 1), 8))
			st2 = band(st2 + band(rshift(v2, fpos % 8), pow2[btr2] - 1), mask)
			wc = wc + 1
			hw[wc] = fdt.s[st2] or 0
			btr1 = fdt.n[st1] or 0
			st1 = fdt.t[st1] or 0
			btr2 = fdt.n[st2] or 0
			st2 = fdt.t[st2] or 0
		end
		wc = wc + 1
		if wc > 255 then err(0, "rhu: wc > 255") end
	else
		wc = hb - 127
		while i < wc do
			bt = bt + 1
			local byte = bget(dat, bt)
			hw[i] = rshift(byte, 4)
			hw[i + 1] = band(byte, 15)
			i = i + 2
		end
		bt = bt + 1
	end
	local wes = 0
	for k = 0, wc - 1 do
		local wt = hw[k]
		if wt > 11 then err(0, "rhu: wt > 11") end
		if wt ~= 0 then
			wes = wes + pow2[wt - 1]
		end
	end
	local mb = msb(wes) + 1
	local ts = pow2[mb]
	local rem = ts - wes
	hw[wc] = msb(rem) + 1
	wc = wc + 1
	for k = 0, wc - 1 do
		local wt = hw[k]
		local nw = (wt ~= 0) and (mb + 1 - wt) or 0
		hw[k] = nw
		rc[nw] = (rc[nw] or 0) + 1
	end
	local syms = {}
	local nb = {}
	for k = 0, ts - 1 do
		syms[k] = 0
		nb[k] = 0
	end
	ri[mb] = 0
	for k = mb, 1, -1 do
		local pv = ri[k]
		local nxt = pv + rc[k] * pow2[mb - k]
		ri[k - 1] = nxt
		for j = pv, nxt - 1 do
			nb[j] = k
		end
	end
	for k = 0, wc - 1 do
		local bits = hw[k]
		if bits ~= 0 then
			local code = ri[bits]
			local nxt = code + pow2[mb - bits]
			ri[bits] = nxt
			for j = code, nxt - 1 do
				syms[j] = k
			end
		end
	end
	return bt, {
		n = nb,
		b = mb,
		s = syms
	}
end

local _, dllt = rfse({
	81, 16, 99, 140, 49, 198, 24, 99, 12, 33, 196, 24, 99, 102, 102, 134, 70, 146, 4
}, 0, 6)

local _, dmlt = rfse({
	33, 20, 196, 24, 99, 140, 33, 132, 16, 66, 8, 33, 132, 16, 66, 8, 33, 68, 68, 68, 68, 68, 68, 68, 68, 36, 9
}, 0, 6)

local _, doct = rfse({
	32, 132, 16, 66, 102, 70, 68, 68, 68, 68, 36, 73, 2
}, 0, 5)

local function b2bl(b, s)
	local bl = {}
	local i = 0
	while b[i] ~= nil do
		bl[i] = s
		s = s + pow2[b[i]]
		i = i + 1
	end
	return bl
end

local llb_i32 = { 0, 0, 0, 0, 16843009, 50528770, 134678020, 202050057, 269422093 }
local llb = {}
for i = 1, 9 do
	local v = llb_i32[i]
	for j = 0, 3 do
		llb[(i - 1) * 4 + j] = band(rshift(v, j * 8), 255)
	end
end

local llbl = b2bl(llb, 0)

local mlb_i32 = { 0, 0, 0, 0, 0, 0, 0, 0, 16843009, 50528770, 117769220, 185207048, 252579084, 16 }
local mlb = {}
for i = 1, 13 do
	local v = mlb_i32[i]
	for j = 0, 3 do
		mlb[(i - 1) * 4 + j] = band(rshift(v, j * 8), 255)
	end
end
mlb[52] = 16

local mlbl = b2bl(mlb, 3)

local function dhu(dat, out, hu)
	local len = blen(dat)
	local ss = blen(out)
	local lb = bget(dat, len - 1)
	local msk = pow2[hu.b] - 1
	local eb = -hu.b
	if lb == 0 then err(0) end
	local st = 0
	local btr = hu.b
	local pos = len * 8 - 8 + msb(lb) - btr
	local i = -1
	while pos > eb and i < ss do
		local cbt = math.floor(pos / 8)
		local raw = bor(bget(dat, cbt), bor(lshift(bget(dat, cbt + 1), 8), lshift(bget(dat, cbt + 2), 16)))
		local val = rshift(raw, pos % 8)
		st = band(bor(lshift(st, btr), val), msk)
		i = i + 1
		bset(out, i, hu.s[st])
		btr = hu.n[st]
		pos = pos - btr
	end
	if pos ~= eb or i + 1 ~= ss then err(0) end
end

local function dhu4(dat, out, hu)
	local bt = 6
	local ss = blen(out)
	local sz1 = math.floor((ss + 3) / 4)
	local sz2 = sz1 * 2
	local sz3 = sz1 + sz2
	local l1 = bor(bget(dat, 0), lshift(bget(dat, 1), 8))
	dhu(subarray(dat, bt, bt + l1), subarray(out, 0, sz1), hu)
	bt = bt + l1
	local l2 = bor(bget(dat, 2), lshift(bget(dat, 3), 8))
	dhu(subarray(dat, bt, bt + l2), subarray(out, sz1, sz2), hu)
	bt = bt + l2
	local l3 = bor(bget(dat, 4), lshift(bget(dat, 5), 8))
	dhu(subarray(dat, bt, bt + l3), subarray(out, sz2, sz3), hu)
	bt = bt + l3
	dhu(subarray(dat, bt, blen(dat)), subarray(out, sz3, ss), hu)
end

local function rzb(dat, st, out)
	local bt = st.b
	local b0 = bget(dat, bt)
	local btype = band(rshift(b0, 1), 3)
	st.l = band(b0, 1)
	local sz = bor(rshift(b0, 3), bor(lshift(bget(dat, bt + 1), 5), lshift(bget(dat, bt + 2), 13)))
	bt = bt + 3
	local ebt = bt + sz
	local dlen = blen(dat)
	if btype == 1 then
		if bt >= dlen then return nil end
		st.b = bt + 1
		local val = bget(dat, bt)
		if out then
			fill(out, val, st.y, st.y + sz)
			st.y = st.y + sz
			return out
		end
		local r = {}
		for i = 1, sz do r[i] = val end
		return r
	end
	if ebt > dlen then return nil end
	if btype == 0 then
		st.b = ebt
		if out then
			bcopy(out, subarray(dat, bt, ebt), st.y)
			st.y = st.y + sz
			return out
		end
		return slc(dat, bt, ebt)
	end
	if btype == 2 then
		local b3 = bget(dat, bt)
		local lbt = band(b3, 3)
		local sf = band(rshift(b3, 2), 3)
		local lss = rshift(b3, 4)
		local lcs = 0
		local s4 = 0
		if lbt < 2 then
			if band(sf, 1) ~= 0 then
				bt = bt + 1
				local ext = lshift(bget(dat, bt), 4)
				if band(sf, 2) ~= 0 then
					bt = bt + 1
					ext = bor(ext, lshift(bget(dat, bt), 12))
				end
				lss = bor(lss, ext)
			else
				lss = rshift(b3, 3)
			end
		else
			s4 = sf
			if sf < 2 then
				bt = bt + 1
				local x1 = bget(dat, bt)
				bt = bt + 1
				local x2 = bget(dat, bt)
				lss = bor(lss, lshift(band(x1, 63), 4))
				lcs = bor(rshift(x1, 6), lshift(x2, 2))
			elseif sf == 2 then
				bt = bt + 1
				local x1 = bget(dat, bt)
				bt = bt + 1
				local x2 = bget(dat, bt)
				bt = bt + 1
				local x3 = bget(dat, bt)
				lss = bor(lss, bor(lshift(x1, 4), lshift(band(x2, 3), 12)))
				lcs = bor(rshift(x2, 2), lshift(x3, 6))
			else
				bt = bt + 1
				local x1 = bget(dat, bt)
				bt = bt + 1
				local x2 = bget(dat, bt)
				bt = bt + 1
				local x3 = bget(dat, bt)
				bt = bt + 1
				local x4 = bget(dat, bt)
				lss = bor(lss, bor(lshift(x1, 4), lshift(band(x2, 63), 12)))
				lcs = bor(rshift(x2, 6), bor(lshift(x3, 2), lshift(x4, 10)))
			end
		end
		bt = bt + 1
		local buf
		if out then
			buf = subarray(out, st.y, st.y + st.m)
		else
			buf = new_zeros(st.m)
		end
		local spl = blen(buf) - lss
		if lbt == 0 then
			bcopy(buf, subarray(dat, bt, bt + lss), spl)
			bt = bt + lss
		elseif lbt == 1 then
			fill(buf, bget(dat, bt), spl, blen(buf))
			bt = bt + 1
		else
			local hu = st.h
			if lbt == 2 then
				local nbt, nhu = rhu(dat, bt)
				lcs = lcs + bt - nbt
				bt = nbt
				hu = nhu
				st.h = hu
			elseif not hu then
				err(0)
			end
			local lsrc = subarray(dat, bt, bt + lcs)
			bt = bt + lcs
			local ldst = subarray(buf, spl, blen(buf))
			if s4 ~= 0 then
				dhu4(lsrc, ldst, hu)
			else
				dhu(lsrc, ldst, hu)
			end
		end
		local ns = bget(dat, bt)
		bt = bt + 1
		if ns ~= 0 then
			if ns == 255 then
				local x1 = bget(dat, bt)
				local x2 = bget(dat, bt + 1)
				bt = bt + 2
				ns = bor(x1, lshift(x2, 8)) + 0x7F00
			elseif ns > 127 then
				local x1 = bget(dat, bt)
				bt = bt + 1
				ns = bor(lshift(ns - 128, 8), x1)
			end
			local scm = bget(dat, bt)
			bt = bt + 1
			if band(scm, 3) ~= 0 then err(0) end
			local dts = { [0] = dmlt, [1] = doct, [2] = dllt }
			for i = 2, 0, -1 do
				local md = band(rshift(scm, i * 2 + 2), 3)
				if md == 1 then
					local val = bget(dat, bt)
					bt = bt + 1
					dts[i] = {
						s = { [0] = val },
						n = { [0] = 0 },
						t = { [0] = 0 },
						b = 0
					}
				elseif md == 2 then
					local nbt, ndt = rfse(dat, bt, 9 - band(i, 1))
					bt = nbt
					dts[i] = ndt
				elseif md == 3 then
					if not st.t then err(0) end
					dts[i] = st.t[i]
				end
			end
			st.t = dts
			local mlt, oct, llt = dts[0], dts[1], dts[2]
			local lb = bget(dat, ebt - 1)
			if lb == 0 then err(0) end
			local spos = ebt * 8 - 8 + msb(lb) - llt.b
			local cbt = math.floor(spos / 8)
			local oubt = 0
			local lst = band(rshift(bor(bget(dat, cbt), lshift(bget(dat, cbt + 1), 8)), spos % 8), pow2[llt.b] - 1)
			spos = spos - oct.b
			cbt = math.floor(spos / 8)
			local ost = band(rshift(bor(bget(dat, cbt), lshift(bget(dat, cbt + 1), 8)), spos % 8), pow2[oct.b] - 1)
			spos = spos - mlt.b
			cbt = math.floor(spos / 8)
			local mst = band(rshift(bor(bget(dat, cbt), lshift(bget(dat, cbt + 1), 8)), spos % 8), pow2[mlt.b] - 1)
			while ns > 0 do
				ns = ns - 1
				local llc = llt.s[lst]
				local lbtr = llt.n[lst]
				local mlc = mlt.s[mst]
				local mbtr = mlt.n[mst]
				local ofc = oct.s[ost]
				local obtr = oct.n[ost]

				spos = spos - ofc
				cbt = math.floor(spos / 8)
				local ofp = pow2[ofc]
				local off = ofp + band(rshift(b4(dat, cbt), spos % 8), ofp - 1)

				local mxb = mlb[mlc]
				spos = spos - mxb
				cbt = math.floor(spos / 8)
				local mraw = bor(bget(dat, cbt), bor(lshift(bget(dat, cbt + 1), 8), lshift(bget(dat, cbt + 2), 16)))
				local ml = mlbl[mlc] + band(rshift(mraw, spos % 8), pow2[mxb] - 1)

				local lxb = llb[llc]
				spos = spos - lxb
				cbt = math.floor(spos / 8)
				local lraw = bor(bget(dat, cbt), bor(lshift(bget(dat, cbt + 1), 8), lshift(bget(dat, cbt + 2), 16)))
				local ll = llbl[llc] + band(rshift(lraw, spos % 8), pow2[lxb] - 1)

				spos = spos - lbtr
				cbt = math.floor(spos / 8)
				lst = llt.t[lst] + band(rshift(bor(bget(dat, cbt), lshift(bget(dat, cbt + 1), 8)), spos % 8), pow2[lbtr] - 1)
				spos = spos - mbtr
				cbt = math.floor(spos / 8)
				mst = mlt.t[mst] + band(rshift(bor(bget(dat, cbt), lshift(bget(dat, cbt + 1), 8)), spos % 8), pow2[mbtr] - 1)
				spos = spos - obtr
				cbt = math.floor(spos / 8)
				ost = oct.t[ost] + band(rshift(bor(bget(dat, cbt), lshift(bget(dat, cbt + 1), 8)), spos % 8), pow2[obtr] - 1)

				if off > 3 then
					st.o[2] = st.o[1]
					st.o[1] = st.o[0]
					off = off - 3
					st.o[0] = off
				else
					local idx = off - ((ll ~= 0) and 1 or 0)
					if idx ~= 0 then
						off = (idx == 3) and (st.o[0] - 1) or st.o[idx]
						if idx > 1 then st.o[2] = st.o[1] end
						st.o[1] = st.o[0]
						st.o[0] = off
					else
						off = st.o[0]
					end
				end
				for i = 0, ll - 1 do
					bset(buf, oubt + i, bget(buf, spl + i))
				end
				oubt = oubt + ll
				spl = spl + ll
				local stin = oubt - off
				if stin < 0 then
					local len = -stin
					local bs = st.e + stin
					if len > ml then len = ml end
					for i = 0, len - 1 do
						bset(buf, oubt + i, bget(st.w, bs + i))
					end
					oubt = oubt + len
					ml = ml - len
					stin = 0
				end
				for i = 0, ml - 1 do
					bset(buf, oubt + i, bget(buf, stin + i))
				end
				oubt = oubt + ml
			end
			local bufl = blen(buf)
			if oubt ~= spl then
				while spl < bufl do
					bset(buf, oubt, bget(buf, spl))
					oubt = oubt + 1
					spl = spl + 1
				end
			else
				oubt = bufl
			end
			if out then
				st.y = st.y + oubt
			else
				buf = slc(buf, 0, oubt)
			end
		elseif out then
			st.y = st.y + lss
			if spl ~= 0 then
				for i = 0, lss - 1 do
					bset(buf, i, bget(buf, spl + i))
				end
			end
		elseif spl ~= 0 then
			buf = slc(buf, spl)
		end
		st.b = ebt
		return buf
	end
	err(2)
end

local function cct(bufs, ol)
	if #bufs == 1 then return bufs[1] end
	local buf = new_zeros(ol)
	local b = 0
	for i = 1, #bufs do
		local chk = bufs[i]
		bcopy(buf, chk, b)
		b = b + blen(chk)
	end
	return buf
end

local function decompress(dat, buf)
	local bufs = {}
	local nb = buf and 0 or 1
	local bt = 0
	local ol = 0
	while blen(dat) > 0 do
		local st = rzfh(dat, nb ~= 0 and nb or buf)
		if type(st) == "table" then
			if nb ~= 0 then
				buf = nil
				if blen(st.w) == st.u then
					buf = st.w
					bufs[#bufs + 1] = buf
					ol = ol + st.u
				end
			else
				bufs[#bufs + 1] = buf
				st.e = 0
			end
			while st.l == 0 do
				local blk = rzb(dat, st, buf)
				if not blk then err(5) end
				if buf then
					st.e = st.y
				else
					bufs[#bufs + 1] = blk
					ol = ol + blen(blk)
					local wlen = blen(st.w)
					local blklen = blen(blk)
					cpw(st.w, 0, blklen, wlen)
					bcopy(st.w, blk, wlen - blklen)
				end
			end
			bt = st.b + st.c * 4
		else
			bt = st
		end
		dat = subarray(dat, bt, blen(dat))
	end
	return cct(bufs, ol)
end

local Decompress = {}
Decompress.__index = Decompress

function Decompress.new(ondata)
	return setmetatable({
		ondata = ondata,
		c = {},
		l = 0,
		z = 0,
		s = nil
	}, Decompress)
end

function Decompress:push(chunk, final)
	if type(self.s) == "number" then
		local sub = math.min(blen(chunk), self.s)
		chunk = subarray(chunk, sub, blen(chunk))
		self.s = self.s - sub
	end
	local sl = blen(chunk)
	local ncs = sl + self.l
	if not self.s or self.s == 0 then
		if final then
			if ncs == 0 then
				if self.ondata then self.ondata({}, true) end
				return
			end
			if ncs < 5 then err(5) end
		elseif ncs < 18 then
			self.c[#self.c + 1] = chunk
			self.l = ncs
			return
		end
		if self.l ~= 0 then
			self.c[#self.c + 1] = chunk
			chunk = cct(self.c, ncs)
			self.c = {}
			self.l = 0
		end
		self.s = rzfh(chunk)
		if type(self.s) == "number" then
			return self:push(chunk, final)
		end
	end
	if type(self.s) ~= "number" then
		if ncs < (self.z ~= 0 and self.z or 3) then
			if final then err(5) end
			self.c[#self.c + 1] = chunk
			self.l = ncs
			return
		end
		if self.l ~= 0 then
			self.c[#self.c + 1] = chunk
			chunk = cct(self.c, ncs)
			self.c = {}
			self.l = 0
		end
		if self.z == 0 then
			local b = self.s.b
			local b0 = bget(chunk, b)
			if band(b0, 2) ~= 0 then
				self.z = 4
			else
				self.z = 3 + bor(rshift(b0, 3), bor(lshift(bget(chunk, b + 1), 5), lshift(bget(chunk, b + 2), 13)))
			end
			if ncs < self.z then
				if final then err(5) end
				self.c[#self.c + 1] = chunk
				self.l = ncs
				return
			end
		end
		self.z = 0
		while true do
			local blk = rzb(chunk, self.s)
			if not blk then
				if final then err(5) end
				local adc = subarray(chunk, self.s.b, blen(chunk))
				self.s.b = 0
				self.c[#self.c + 1] = adc
				self.l = self.l + blen(adc)
				return
			else
				if self.ondata then self.ondata(blk, false) end
				local wlen = blen(self.s.w)
				local blklen = blen(blk)
				cpw(self.s.w, 0, blklen, wlen)
				bcopy(self.s.w, blk, wlen - blklen)
			end
			if self.s.l ~= 0 then
				local rest = subarray(chunk, self.s.b, blen(chunk))
				self.s = self.s.c * 4
				self:push(rest, final)
				return
			end
		end
	elseif final then
		err(5)
	end
end

local b64_map = {}
for i = 0, 25 do b64_map[65 + i] = i end
for i = 0, 25 do b64_map[97 + i] = i + 26 end
for i = 0, 9 do b64_map[48 + i] = i + 52 end
b64_map[43] = 62
b64_map[47] = 63
b64_map[45] = 62
b64_map[95] = 63

local function base64(bytes)
	local out = {}
	local o = 1
	local len = #bytes
	local i = 1
	while i <= len do
		local a = b64_map[bytes[i]]
		i = i + 1
		if a ~= nil then
			local b
			while i <= len do
				b = b64_map[bytes[i]]
				i = i + 1
				if b ~= nil then break end
			end
			if b == nil then break end
			local c, c_pad = nil, false
			while i <= len do
				local v = bytes[i]
				i = i + 1
				if v == 61 then
					c_pad = true
					break
				end
				c = b64_map[v]
				if c ~= nil then break end
			end
			local d, d_pad = nil, false
			if not c_pad then
				while i <= len do
					local v = bytes[i]
					i = i + 1
					if v == 61 then
						d_pad = true
						break
					end
					d = b64_map[v]
					if d ~= nil then break end
				end
			end
			local n = a * 262144 + b * 4096 + (c or 0) * 64 + (d or 0)
			out[o] = math.floor(n / 65536) % 256
			o = o + 1
			if c ~= nil and not c_pad then
				out[o] = math.floor(n / 256) % 256
				o = o + 1
				if d ~= nil and not d_pad then
					out[o] = n % 256
					o = o + 1
				end
			end
		end
	end
	return out
end

return {
	ZstdErrorCode = ZstdErrorCode,
	decompress = decompress,
	Decompress = Decompress,
	base64 = base64
}
