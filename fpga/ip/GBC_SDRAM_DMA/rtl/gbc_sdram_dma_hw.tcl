
package require -exact qsys 16.1

set_module_property DESCRIPTION "GBC SDRAM DMA"
set_module_property NAME gbc_sdram_dma
set_module_property VERSION 1.0
set_module_property GROUP "GBC"
set_module_property DISPLAY_NAME "GBC SDRAM DMA"
set_module_property INSTANTIATE_IN_SYSTEM_MODULE true
set_module_property EDITABLE true

add_fileset QUARTUS_SYNTH QUARTUS_SYNTH "" ""
set_fileset_property QUARTUS_SYNTH TOP_LEVEL gbc_sdram_dma
add_fileset_file gbc_sdram_dma.v VERILOG PATH gbc_sdram_dma.v TOP_LEVEL_FILE

add_parameter ADDRESS_BITS INTEGER 22
set_parameter_property ADDRESS_BITS HDL_PARAMETER true

add_parameter MAX_BURST INTEGER 63
set_parameter_property MAX_BURST HDL_PARAMETER true

# Clock
add_interface clock clock end
add_interface_port clock iCLK clk Input 1

# Reset
add_interface reset reset end
set_interface_property reset associatedClock clock
set_interface_property reset synchronousEdges DEASSERT
add_interface_port reset iRESET reset Input 1

# Avalon SDRAM master
add_interface avl avalon start
set_interface_property avl addressUnits WORDS
set_interface_property avl associatedClock clock
set_interface_property avl associatedReset reset
set_interface_property avl burstcountUnits WORDS
set_interface_property avl burstOnBurstBoundariesOnly false
set_interface_property avl linewrapBursts false
set_interface_property avl maximumPendingReadTransactions 1
set_interface_property avl readLatency 0
set_interface_property avl readWaitTime 0
set_interface_property avl timingUnits Cycles

add_interface_port avl oAVL_ADDRESS address Output ADDRESS_BITS
add_interface_port avl oAVL_READ read Output 1
add_interface_port avl oAVL_BURST_COUNT burstcount Output 6
add_interface_port avl oAVL_BYTE_ENABLE byteenable Output 2
add_interface_port avl iAVL_WAIT_REQUEST waitrequest Input 1
add_interface_port avl iAVL_READ_DATA readdata Input 16
add_interface_port avl iAVL_READ_DATA_VALID readdatavalid Input 1

# Comando e dati
add_interface ctrl conduit end
set_interface_property ctrl associatedClock clock
set_interface_property ctrl ENABLED true

add_interface_port ctrl iSTART start Input 1
add_interface_port ctrl iBASE_ADDRESS base_address Input ADDRESS_BITS
add_interface_port ctrl iWORD_COUNT word_count Input 16
add_interface_port ctrl oDATA data Output 16
add_interface_port ctrl oDATA_VALID data_valid Output 1
add_interface_port ctrl oBUSY busy Output 1
add_interface_port ctrl oDONE done Output 1
