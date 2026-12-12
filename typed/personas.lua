local Personas={}
local records=require('typed.persona_data')
function Personas.get(id) return records[id] end
return Personas
