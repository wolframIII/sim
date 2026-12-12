package.path='./?.lua;'..package.path
local Store=require('src.store')
local Engine=require('src.engine')
local path=arg[1] or 'work/cafe.sqlite3'
local e=Engine.new(Store.open(path))
local who=arg[2] or e:snapshot().current
local result=e:fixture_turn(who)
print(result.beat)
print(who..': '..result.reply)
