# Repairs for the fitter's model of the chip (mapper.vo), see test.sh.
# The flip-flop is instantiated without a name, which only a primitive may do.
s/^\tPRIM_DFFE (Q,/\tPRIM_DFFE ff (Q,/
# The bidirectional pin is written as one buffer with three outputs.  The
# model connects both Q and PAD to the pin, so the pin's driver is enough.
s/^\toutput PAD;/\tinout PAD;/
s/^\tbuf (Q, A, EN, PAD);/\tbufif1 (PAD, A, EN);/
