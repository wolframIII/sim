local Personas={}
local records={
  mina={name='Mina',age=26,style='observant, warm, lightly playful',mood='curious',private='considering a career change'},
  ren={name='Ren',age=28,style='dryly funny, thoughtful, gentle',mood='relaxed',private='saving for a coast trip'},
}
function Personas.get(id) return records[id] end
return Personas
