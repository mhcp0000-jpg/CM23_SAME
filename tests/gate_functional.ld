ENTRY(_start)
SECTIONS
{
  .text 0x80001000 : { *(.text.init) *(.text*) }
}
