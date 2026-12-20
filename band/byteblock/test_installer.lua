-- Exercise the actual package with a private in-memory filesystem and no command execution.
local folder = arg[1]
local function bytes(name)
    local file = assert(io.open(folder..'/'..name,'rb'))
    local data = file:read('*a')
    file:close()
    return data
end
local data = bytes('MinutapeSetup.face')
local function word(at, width)
    local n = 0
    for i=at+width,at+1,-1 do n=n*256+data:byte(i) end
    return n
end
local build,name = '27','Minutape'
local iconName,elfName = 'fbminute.png','fbminute.elf'
local marker = '/tmp/freeband_byteblock_attempt'
local setupID = data:sub(41,50)
assert(setupID=='733648029\0' or setupID=='733648030\0')
if arg[2]=='gnu' then assert(setupID=='733648029\0') end
assert(data:sub(105,105+#name+10)==name..' Installer\0')
assert(word(28,2)==1 and word(30,2)==1 and word(32,4)==384 and word(172,4)==384)
local offset = 256
local blocks = {}
for pair,count in ipairs({2,0,1,0,0,3,0,0,0,0}) do
    local kind = pair-1
    assert(word(176+8*kind,4)==count and word(180+8*kind,4)==offset)
    blocks[kind]={}
    for i=1,count do
        assert(word(offset,3)==i-1 and word(offset+3,1)==kind)
        local start,size = word(offset+8,4),word(offset+12,4)
        assert(start+size<=#data)
        blocks[kind][i] = {start=start,size=size}
        offset=offset+16
    end
end
for i,kind in ipairs({2,5}) do
    assert(blocks[0][i].start==offset and blocks[0][i].size==16 and word(offset,4)==kind*2^24)
    offset=offset+16
end
local preview = 12+word(offset+8,4)
assert(blocks[2][1].start==offset+preview and blocks[2][1].size==preview)
assert(data:sub(offset+1,offset+preview)==data:sub(offset+preview+1,offset+2*preview))
offset=offset+2*preview
local assets={}
for i,name in ipairs({'main.lua',iconName,elfName}) do
    local block = blocks[5][i]
    local path = 'lua/'..name
    assert(block.start==offset and word(offset,3)==block.size-20-#path and word(offset+3,1)==#path)
    assert(data:sub(offset+5,offset+20+#path)==string.rep('\0',16)..path)
    assets[name]=data:sub(offset+21+#path,offset+block.size)
    offset=offset+block.size
end
assert(offset==#data)
local icon,app=bytes('minutape.png'),bytes('Minutape-M2552B1-3.201.026.elf')
assert(app:find('dev.freeband.minutape',1,true) and not app:find('dev.freeband.probe',1,true))
assert(assets[iconName]==icon and icon:sub(17,24)==string.rep('\0\0\0p',2))
assert(assets[elfName]==app and app:find('/data/'..iconName,1,true))

local function exercise(options)
    local click,title,status,detail
    local function object(_,p)
        if p.text=='Reboot before updating' then detail=p end
        function p:set(s) self.text=s.text end
        function p:clear_flag(f) self[f]=false end
        function p:add_flag(f) self[f]=true end
        function p:onClicked(fn) click=fn end
        if p.text=='Install' then title=p end
        if p.text=='Global 3.201.026' then status=p end
        return p
    end
    local lv={Object=object,Label=object,FLAG={SCROLLABLE=1,EVENT_BUBBLE=2,CLICKABLE=3},ALIGN={CENTER=1},
              Font=function(_,size) return size end,OPA=function(n) return n end}
    local files={['/proc/modules']=options.modules,[marker]=options.previous}
    for name,asset in pairs(assets) do files['setup/'..name]=asset end
    local writes,loads,commands=0,0,0
    local function open(path,mode)
        if mode:sub(1,1)=='r' and not files[path] then return nil end
        local lines = (files[path] or ''):gmatch('[^\n]+')
        return {read=function(_,what) if what=='*l' then return lines() end return files[path] end,
                close=function() return true end,
                write=function(_,content)
                    writes=writes+1
                    files[path]=options.short==path and content:sub(2) or content
                end}
    end
    local function execute(command)
        commands=commands+1
        if command=='getprop ro.build.version > /tmp/freeband_byteblock_version' then
            files['/tmp/freeband_byteblock_version']=options.version or '3.201.026\n'
            return 0
        end
        assert(command=='insmod /data/fbminute.elf fbminute')
        assert(files['/data/'..iconName]==icon and files['/data/'..elfName]==app)
        assert(files[marker]==build..'P?')
        loads=loads+1
        if options.fail then return nil,'exit',7 end
        return 0
    end
    local function mount()
        local env={require=function(name) assert(name=='lvgl'); return lv end,SCRIPT_PATH='setup/',
                   os={execute=execute},io={open=open},tostring=tostring}
        setfenv(assert(loadstring(assets['main.lua'],'@lua/main.lua')),env)()
    end
    mount()
    assert(commands==0 and writes==0 and loads==0)
    click()
    if options.confirm then
        assert(title.text=='I rebooted' and loads==0 and writes==0)
        click()
    end
    if options.load then
        assert(title.text=='Check status')
        assert(status.text==(options.fail and 'Loader: exit 7' or 'Loader accepted'))
        local before=commands
        click()
        assert(status.text=='No native report yet')
        for suffix,message in pairs({['T?']='Callback scheduled',DN='App ID in use',
            NY='No registry entry',MN='No launcher entry',HY='Icon marked hidden',
            VN='Icon listed',ON=name..' page opened',EN='Page creation failed',['X?']='No valid report'}) do
            files[marker]=build..suffix
            click()
            assert(status.text==message,status.text)
            if suffix=='HY' then assert(detail.text==build..'HY / D6 busy') end
        end
        for _,suffix in ipairs({'WN','ZN','KN','GN','SN','JN','QN'}) do
            files[marker]=build..suffix
            mount(); click()
            assert(detail.text==build..suffix..' / D6 free' and loads==1 and writes==3)
        end
        files[marker]=build..'VN'
        mount(); click()
        assert(status.text=='Icon listed' and commands==before and loads==1 and writes==3)
        if not options.fail and options.modules then
            files[marker]=nil
            mount()
            assert(title.text=='Install' and commands==before and loads==1)
            click()
            assert(status.text=='Loader accepted' and loads==2 and writes==6)
            mount(); click()
            assert(title.text=='Check status' and loads==2 and writes==6)
        end
        return
    end
    click()
    assert(title.text==options.title,title.text)
    assert(loads==0 and writes==(options.writes or 0))
end
exercise{modules='other,0\n',load=true}
exercise{version='3_201_026',confirm=true,load=true}
exercise{title='Already loaded',modules='other,0\nfreeband_byteblock,0\n'}
exercise{title='Already loaded',modules='fbprobe,0\n'}
exercise{title='Already loaded',modules='fbminute,0\n'}
for _,previous in ipairs({'21ON','22ON','23SN','24SN','25SN','26SN'}) do
    exercise{title='Stopped',modules='',previous=previous}
end
exercise{title='Unavailable',version='3.201.016'}
exercise{title='Icon error',modules='',short='/data/'..iconName,writes=1}
exercise{title='App error',modules='',short='/data/'..elfName,writes=2}
exercise{title='Stopped',modules='',short='/tmp/freeband_byteblock_attempt',writes=3}
exercise{modules='',fail=true,load=true}
print(name..': package layout, icon, ELF, explicit load, refusal, readback, reboot and re-entry checks passed')
