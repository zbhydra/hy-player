/* Keep the RELRO round-up inside its file-backed writable LOAD. */
SECTIONS {
    .data.rel.ro : {
        *(.data.rel.ro .data.rel.ro.*)
        BYTE(0)
        . = ALIGN(CONSTANT(MAXPAGESIZE));
    }
}
INSERT AFTER .got.plt;
