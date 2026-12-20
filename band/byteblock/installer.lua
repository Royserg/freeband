-- Native timer setup, Global 3.201.026 only. See docs/BYTEBLOCK.md.
local lv = require('lvgl')
local build = '27'
local module = 'fbminute'
local icon = module..'.png'
local root = lv.Object(nil, {w=336,h=480,pad_all=0,border_width=0,radius=0,bg_color=0,bg_opa=lv.OPA(100)})
root:clear_flag(lv.FLAG.SCROLLABLE)
root:add_flag(lv.FLAG.EVENT_BUBBLE)
root:clear_flag(lv.FLAG.CLICKABLE)
local function label(parent, text, y, size, color)
    return lv.Label(parent, {text=text, text_color=color, text_font=lv.Font('MiSans-Demibold',size,'normal'),
        align={type=lv.ALIGN.CENTER,x_ofs=0,y_ofs=y}})
end
label(root,APP_NAME,-164,32,0xffffff)
label(root,'Native app '..MINUTAPE_VERSION,-124,22,0xc8c8c8)
local status = label(root,'Global 3.201.026',68,22,0xffffff)
local detail = label(root,'Reboot before updating',102,20,0xc8c8c8)
label(root,'Hold outside to change clock',156,18,0xc8c8c8)
local button = lv.Object(root,{w=252,h=88,radius=12,border_width=0,pad_all=0,
    bg_color=0xffffff,bg_opa=lv.OPA(100),align=lv.ALIGN.CENTER})
button:clear_flag(lv.FLAG.SCROLLABLE)
button:add_flag(lv.FLAG.EVENT_BUBBLE)
button:add_flag(lv.FLAG.CLICKABLE)
local title = label(button,'Install',0,28,0)
local state = 'ready'
local function show(text, first, second)
    title:set{text=text}
    status:set{text=first}
    detail:set{text=second}
end
local function succeeded(result) return result==true or result==0 end
local function read(path)
    local file = io.open(path,'rb')
    if not file then return nil end
    local bytes = file:read('*a')
    file:close()
    return bytes
end
local function store(path, bytes)
    local file = io.open(path,'wb')
    if not file then return false end
    file:write(bytes)
    file:close()
    return read(path)==bytes
end
local function copy(name, size)
    local bytes = read(SCRIPT_PATH..name)
    return bytes and #bytes==size and store('/data/'..name,bytes)
end
local function compatible()
    if not (SCRIPT_PATH and os and os.execute and io and io.open) then return false end
    if not succeeded(os.execute('getprop ro.build.version > /tmp/freeband_byteblock_version')) then return false end
    local version = read('/tmp/freeband_byteblock_version') or ''
    local build = version:match('^%s*(%S+)')
    return build=='3.201.026' or build=='3_201_026'
end
local function loaded()
    local file = io.open('/proc/modules','r')
    if not file then return nil end
    local found = false
    while true do
        local line,err = file:read('*l')
        if not line then
            if err then found=nil end
            break
        end
        local name = line:match('^%s*([^,%s]+),')
        if name=='freeband_byteblock' or name=='fbprobe' or name=='fbminute' then found=true; break end
        if not name then found=nil end
    end
    file:close()
    return found
end
local marker = '/tmp/freeband_byteblock_attempt'
local stages = {
    P='No native report yet', I='Native entry', T='Callback scheduled',
    F='Cannot schedule', C='Callback started', D='App ID in use',
    R='Registering page', A='Requesting icon', L='Launcher returned',
    N='No registry entry', B='Checking launcher', M='No launcher entry',
    U='List incomplete', H='Icon marked hidden', V='Icon listed',
    E='Page creation failed', O=APP_NAME..' page opened',
    W='Countdown armed', Z='Countdown paused',
    K='Deadline reached', G='Expired on return',
    S='Deadline alert created', J='Return alert created', Q='Alert refused'
}
local function checkStatus()
    state='report'
    local code = read(marker) or ''
    local stage = code:match('^'..build..'([A-Z])[YN?]$')
    if not stages[stage] then
        return show('Check status','No valid report','Do not load again')
    end
    local old = code:sub(4)
    local id = old=='Y' and 'busy' or old=='N' and 'free' or 'unknown'
    show('Check status',stages[stage],code..' / D6 '..id)
end
if io and io.open and (read(marker) or ''):sub(1,2)==build then checkStatus() end
button:onClicked(function()
    if state=='report' then return checkStatus() end
    if state=='done' then return end
    local confirmed = state=='confirm'
    state='done'
    if not compatible() then return show('Unavailable','Firmware check failed','Requires Global 3.201.026') end
    local present = loaded()
    if present then return show('Already loaded','No new load','Reboot before updating') end
    if read(marker) then return show('Stopped','Already attempted','Reboot before retrying') end
    if present==nil and not confirmed then
        state='confirm'
        return show('I rebooted','Cannot check modules','Reboot first if unsure')
    end
    if not copy(icon,ICON_BYTES) then return show('Icon error','Copy not verified','Check free space') end
    if not copy(module..'.elf',APP_BYTES) then return show('App error','Copy not verified','Check free space') end
    if not store(marker,build..'P?') then return show('Stopped','Restart guard failed','App not loaded') end
    local command = 'insmod /data/'..module..'.elf '..module
    local result,reason,code = os.execute(command)
    state='report'
    if succeeded(result) then
        show('Check status','Loader accepted','Tap to read native result')
    else
        local error = code~=nil and (tostring(reason)..' '..tostring(code)) or tostring(result)
        show('Check status','Loader: '..error,'Load failed. Read result')
    end
end)
