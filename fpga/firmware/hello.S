/* Smallest CPU test: print "HI" over UART forever. No stack, no RAM. */

    .section .init, "ax", @progbits
    .global  _start

_start:
    li   s0, 0xA000          /* UART: 0xA000 = send, 0xA004 bit 0 = busy */
loop:
    li   a0, 'H'
    call putc
    li   a0, 'I'
    call putc
    j    loop

putc:
    lw   t0, 4(s0)
    andi t0, t0, 1
    bnez t0, putc
    sw   a0, 0(s0)
    ret
