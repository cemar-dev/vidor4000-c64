
`timescale 1ns/1ps

module tb_SDRAM_CTRL;

    reg clk = 0;
    reg reset = 1;

    reg sdram_clk = 0;

    initial begin
        #6.25; // sfasato di 180 gradi, come la PLL
        forever #6.25 sdram_clk = ~sdram_clk;
    end

    reg req = 0;
    reg write_enable = 0;
    reg [21:0] addr = 0;
    reg [15:0] data_in = 0;
    reg [1:0] byte_enable = 2'b11;

    wire [15:0] data_out;
    wire done;
    wire ready;
    wire init_done;

    wire [11:0] sdram_addr;
    wire [1:0] sdram_ba;
    wire sdram_cke;
    wire sdram_cs_n;
    wire sdram_ras_n;
    wire sdram_cas_n;
    wire sdram_we_n;
    wire [1:0] sdram_dqm;
    wire [15:0] sdram_dq;

    integer timeout;
    integer errors = 0;
    integer seq_index;
    integer refresh_before;

    // Monitor temporale AUTO REFRESH
    integer tb_cycle_count = 0;
    integer last_refresh_cycle = -1;
    integer current_refresh_gap = 0;
    integer max_refresh_gap = 0;
    integer refresh_window_start_cycle;
    integer refresh_window_end_cycle;
    integer refresh_window_timeout;

    always #6.25 clk = ~clk;

// --------------------------------------------------------
// Monitor intervallo reale tra comandi AUTO REFRESH
// --------------------------------------------------------

always @(posedge clk)
begin
    tb_cycle_count = tb_cycle_count + 1;

    // A ogni reset o reinizializzazione azzera
    // il riferimento temporale del monitor.
    if (reset || !init_done)
    begin
        last_refresh_cycle = -1;
    end
    else if (sdram_cke &&
             !sdram_cs_n &&
             {sdram_ras_n, sdram_cas_n, sdram_we_n} == 3'b001)
    begin
        if (last_refresh_cycle >= 0)
        begin
            current_refresh_gap =
                tb_cycle_count - last_refresh_cycle;

            if (current_refresh_gap > max_refresh_gap)
                max_refresh_gap = current_refresh_gap;

        end

        last_refresh_cycle = tb_cycle_count;
    end
end


    SDRAM_CTRL dut (
        .iCLK(clk),
        .iRESET(reset),
        .iREQ(req),
        .iWRITE(write_enable),
        .iADDR(addr),
        .iDATA(data_in),
        .iBYTE_ENABLE(byte_enable),
        .oDATA(data_out),
        .oDONE(done),
        .oREADY(ready),
        .oINIT_DONE(init_done),
        .oSDRAM_ADDR(sdram_addr),
        .oSDRAM_BA(sdram_ba),
        .oSDRAM_CKE(sdram_cke),
        .oSDRAM_CS_n(sdram_cs_n),
        .oSDRAM_RAS_n(sdram_ras_n),
        .oSDRAM_CAS_n(sdram_cas_n),
        .oSDRAM_WE_n(sdram_we_n),
        .oSDRAM_DQM(sdram_dqm),
        .bSDRAM_DQ(sdram_dq)
    );

    SDRAM_MODEL memory (
        .clk(sdram_clk),
        .cke(sdram_cke),
        .cs_n(sdram_cs_n),
        .ras_n(sdram_ras_n),
        .cas_n(sdram_cas_n),
        .we_n(sdram_we_n),
        .addr(sdram_addr),
        .ba(sdram_ba),
        .dqm(sdram_dqm),
        .dq(sdram_dq)
    );

    // --------------------------------------------------------
    // Attesa controller pronto
    // --------------------------------------------------------

    task wait_ready;
        begin
            timeout = 0;

            while (ready !== 1'b1 && timeout < 100) begin
                @(negedge clk);
                timeout = timeout + 1;
            end

            if (ready !== 1'b1)
                $fatal(1, "ERRORE: timeout attesa READY");
        end
    endtask

    // --------------------------------------------------------
    // Scrittura
    // --------------------------------------------------------

    task write_word;
        input [21:0] address;
        input [15:0] value;
        input [1:0] enables;

        begin
            @(negedge clk);
            wait_ready();
            addr = address;
            data_in = value;
            byte_enable = enables;
            write_enable = 1'b1;
            req = 1'b1;

            @(negedge clk);
            req = 1'b0;

            timeout = 0;

            while (done !== 1'b1 && timeout < 100) begin
                @(negedge clk);
                timeout = timeout + 1;
            end

            if (done !== 1'b1)
                $fatal(1, "ERRORE: timeout scrittura indirizzo %h",
                       address);
        end
    endtask

    // --------------------------------------------------------
    // Lettura e confronto
    // --------------------------------------------------------

    task read_word;
        input [21:0] address;
        input [15:0] expected;

        begin
            @(negedge clk);
            wait_ready();
            addr = address;
            write_enable = 1'b0;
            byte_enable = 2'b11;
            req = 1'b1;

            @(negedge clk);
            req = 1'b0;

            timeout = 0;

            while (done !== 1'b1 && timeout < 100) begin
                @(negedge clk);
                timeout = timeout + 1;
            end

            if (done !== 1'b1)
                $fatal(1, "ERRORE: timeout lettura indirizzo %h",
                       address);

            if (data_out !== expected)
                $fatal(1,
                    "ERRORE LETTURA: addr=%h atteso=%h ricevuto=%h",
                    address, expected, data_out);

            $display("OK LETTURA: addr=%h dato=%h",
                     address, data_out);
        end
    endtask

    // --------------------------------------------------------
    // Test principale
    // --------------------------------------------------------

    initial begin

        $display("----------------------------------------");
        $display(" TEST SDRAM_CTRL - Vidor 4000");
        $display("----------------------------------------");

        repeat (10) @(negedge clk);
        reset = 0;

        $display("Attesa inizializzazione SDRAM...");

        timeout = 0;

        while (init_done !== 1'b1 && timeout < 22000) begin
            @(negedge clk);
            timeout = timeout + 1;
        end

        if (init_done !== 1'b1)
            $fatal(1, "ERRORE: inizializzazione non completata");

        $display("OK: inizializzazione completata");

        // Banco 0, riga 0
        write_word(22'h000123, 16'hA55A, 2'b11);
        read_word(22'h000123, 16'hA55A);

        // Aggiornamento byte basso
        write_word(22'h000123, 16'h12C3, 2'b01);
        read_word(22'h000123, 16'hA5C3);

        // Aggiornamento byte alto
        write_word(22'h000123, 16'h7B00, 2'b10);
        read_word(22'h000123, 16'h7BC3);

        // Nessun byte abilitato: il dato non deve cambiare
        write_word(22'h000123, 16'hFFFF, 2'b00);
        read_word(22'h000123, 16'h7BC3);

        // Banco 1, nuova riga
        write_word({2'd1, 12'h012, 8'h45},
                   16'h3C96, 2'b11);
        read_word({2'd1, 12'h012, 8'h45},
                  16'h3C96);

        // Banco 2
        write_word({2'd2, 12'hABC, 8'hF0},
                   16'hCAFE, 2'b11);
        read_word({2'd2, 12'hABC, 8'hF0},
                  16'hCAFE);

        // Banco 3
        write_word({2'd3, 12'h001, 8'hAA},
                   16'h55AA, 2'b11);
        read_word({2'd3, 12'h001, 8'hAA},
                  16'h55AA);

        // Ritorno al banco 0, ma con una riga differente
        write_word({2'd0, 12'h001, 8'h55},
                   16'h0F0F, 2'b11);
        read_word({2'd0, 12'h001, 8'h55},
                  16'h0F0F);

        // ========================================
        // TEST RICHIESTE CONSECUTIVE
        // ========================================

        $display("Test richieste consecutive...");

        // Otto scritture consecutive
        for (seq_index = 0; seq_index < 8;
             seq_index = seq_index + 1) begin

            write_word(
                {2'd0, 12'h020, seq_index[7:0]},
                16'hA000 + seq_index,
                2'b11
            );

        end

        // Otto letture consecutive e verifica
        for (seq_index = 0; seq_index < 8;
             seq_index = seq_index + 1) begin

            read_word(
                {2'd0, 12'h020, seq_index[7:0]},
                16'hA000 + seq_index
            );

        end

        $display("OK: richieste consecutive completate");

        // ========================================
        // TEST RICHIESTA MANTENUTA ALTA
        // ========================================

        $display("Test richiesta mantenuta alta...");

        wait_ready();

        @(negedge clk);
        addr = 22'h000321;
        data_in = 16'hBEEF;
        byte_enable = 2'b11;
        write_enable = 1'b1;
        req = 1'b1;

        timeout = 0;

        while (done !== 1'b1 && timeout < 100) begin
            @(negedge clk);
            timeout = timeout + 1;
        end

        if (done !== 1'b1)
            $fatal(1, "ERRORE: timeout richiesta mantenuta alta");

        // Mantiene REQ alto per altri 20 cicli
        repeat (20) begin
            @(negedge clk);

            if (done !== 1'b0)
                $fatal(1, "ERRORE: DONE ripetuto con REQ alto");

            if (ready !== 1'b0)
                $fatal(1, "ERRORE: READY alto con REQ non riarmata");
        end

        // Riarmo della richiesta
        @(negedge clk);
        req = 1'b0;

        // Verifica che il controller accetti una nuova operazione
        read_word(22'h000321, 16'hBEEF);

        $display("OK: richiesta eseguita una sola volta");

        // ========================================
        // TEST RESET DURANTE UN'OPERAZIONE
        // ========================================

        $display("Test reset durante operazione...");

        wait_ready();

        // Avvia una scrittura
        @(negedge clk);
        addr = 22'h000456;
        data_in = 16'h1234;
        byte_enable = 2'b11;
        write_enable = 1'b1;
        req = 1'b1;

        // Attende che venga raggiunto lo stato ACTIVE
        wait (memory.bank_active[0] == 1'b1);

        // Reset prima del completamento della scrittura
        @(negedge clk);
        reset = 1'b1;
        req = 1'b0;

        repeat (3) @(negedge clk);

        reset = 1'b0;

        // Attende la nuova inizializzazione
        timeout = 0;

        while (init_done !== 1'b1 && timeout < 22000) begin
            @(negedge clk);
            timeout = timeout + 1;
        end

        if (init_done !== 1'b1)
            $fatal(1, "ERRORE: reinizializzazione dopo reset fallita");

        $display("OK: SDRAM reinizializzata dopo reset");

        // Verifica che il controller sia nuovamente operativo
        write_word(22'h000456, 16'h5678, 2'b11);
        read_word(22'h000456, 16'h5678);

        $display("OK: controller operativo dopo reset");
        refresh_before = memory.refresh_count;

        // Verifica refresh periodico
        $display("Attesa refresh periodico...");

        timeout = 0;

        while (memory.refresh_count < refresh_before + 1 &&
            timeout < 2500) begin
            @(negedge clk);
            timeout = timeout + 1;
        end

        if (memory.refresh_count < refresh_before + 1)
            $fatal(1, "ERRORE: refresh periodico non rilevato");

        $display("OK: refresh rilevati (%0d)",
                 memory.refresh_count);


        // ========================================
        // TEST REFRESH DURANTE TRAFFICO CONTINUO
        // ========================================

        $display("Test refresh durante richieste continue...");

        refresh_before = memory.refresh_count;

        // 100 scritture consecutive, con nuove richieste
        // appena il controller torna disponibile.
        for (seq_index = 0; seq_index < 100;
             seq_index = seq_index + 1) begin

            write_word(
                {2'd0, 12'h030, seq_index[7:0]},
                16'h5A00 + seq_index,
                2'b11
            );

        end

        if (memory.refresh_count <= refresh_before)
            $fatal(1,
                "ERRORE: refresh non eseguito durante il traffico");

        // 100 letture e verifica di tutti i dati.
        // Il traffico prosegue anche dopo il refresh.
        for (seq_index = 0; seq_index < 100;
             seq_index = seq_index + 1) begin

            read_word(
                {2'd0, 12'h030, seq_index[7:0]},
                16'h5A00 + seq_index
            );

        end

        // Deve essere stato eseguito almeno un refresh
        // periodico durante la sequenza di richieste.


        $display("OK: refresh eseguito durante il traffico");
        $display("OK: tutte le 100 scritture e letture verificate");


        // ========================================
        // TEST RICHIESTA DURANTE REFRESH
        // ========================================

        $display("Test richiesta durante refresh...");

        // Attende che il contatore raggiunga la soglia.
        timeout = 0;

        while (dut.rREFRESH_COUNT < 11'd1236 &&
               timeout < 1600) begin
            @(negedge clk);
            timeout = timeout + 1;
        end

        if (dut.rREFRESH_COUNT < 11'd1236)
            $fatal(1,
                "ERRORE: timeout raggiungimento soglia refresh");

        if (ready !== 1'b0)
            $fatal(1,
                "ERRORE: READY attivo alla soglia refresh");

        refresh_before = memory.refresh_count;

        // Presenta la richiesta mentre il refresh ha priorita'.
        addr = 22'h000567;
        data_in = 16'h6D3A;
        byte_enable = 2'b11;
        write_enable = 1'b1;
        req = 1'b1;

        // Verifica che il refresh venga effettivamente eseguito.
        timeout = 0;

        while (memory.refresh_count < refresh_before + 1 &&
               timeout < 30) begin
            @(negedge clk);
            timeout = timeout + 1;
        end

        if (memory.refresh_count < refresh_before + 1)
            $fatal(1,
                "ERRORE: refresh non eseguito con richiesta pendente");

        // La richiesta deve essere eseguita dopo il refresh.
        timeout = 0;

        while (done !== 1'b1 && timeout < 100) begin
            @(negedge clk);
            timeout = timeout + 1;
        end

        if (done !== 1'b1)
            $fatal(1,
                "ERRORE: richiesta persa durante il refresh");

        // REQ resta alto: non deve generare una seconda scrittura.
        repeat (20) begin
            @(negedge clk);

            if (done !== 1'b0)
                $fatal(1,
                    "ERRORE: DONE ripetuto dopo refresh");

            if (ready !== 1'b0)
                $fatal(1,
                    "ERRORE: richiesta non correttamente riarmata");
        end

        @(negedge clk);
        req = 1'b0;

        // Verifica il dato scritto dopo il refresh.
        read_word(22'h000567, 16'h6D3A);

        $display("OK: richiesta conservata durante il refresh");
        $display("OK: nessuna esecuzione duplicata");

        // ========================================
        // TEST CONFINI E MAPPATURA SDRAM
        // ========================================

        $display("Test confini indirizzi SDRAM...");

        // Inizio memoria
        write_word(22'h000000, 16'hA001, 2'b11);

        // Ultima colonna della prima riga
        write_word(22'h0000FF, 16'hA002, 2'b11);

        // Prima colonna della seconda riga
        write_word(22'h000100, 16'hA003, 2'b11);

        // Ultima parola del banco 0
        write_word(22'h0FFFFF, 16'hA004, 2'b11);

        // Inizio banco 1
        write_word(22'h100000, 16'hB001, 2'b11);

        // Fine banco 1
        write_word(22'h1FFFFF, 16'hB002, 2'b11);

        // Inizio banco 2
        write_word(22'h200000, 16'hC001, 2'b11);

        // Fine banco 2
        write_word(22'h2FFFFF, 16'hC002, 2'b11);

        // Inizio banco 3
        write_word(22'h300000, 16'hD001, 2'b11);

        // Ultimo indirizzo fisico della SDRAM
        write_word(22'h3FFFFF, 16'hD002, 2'b11);

        // Verifica lettura di tutti gli indirizzi
        read_word(22'h000000, 16'hA001);
        read_word(22'h0000FF, 16'hA002);
        read_word(22'h000100, 16'hA003);
        read_word(22'h0FFFFF, 16'hA004);
        read_word(22'h100000, 16'hB001);
        read_word(22'h1FFFFF, 16'hB002);
        read_word(22'h200000, 16'hC001);
        read_word(22'h2FFFFF, 16'hC002);
        read_word(22'h300000, 16'hD001);
        read_word(22'h3FFFFF, 16'hD002);

        $display("OK: confini memoria e banchi verificati");

        // ========================================
        // TEST CUMULATIVO: 4096 REFRESH IN 64 ms
        // ========================================

        $display("Test cumulativo 4096 refresh entro 64 ms...");

        refresh_before = memory.refresh_count;
        refresh_window_timeout = 0;

        // Attende il primo refresh dopo il riferimento.
        while (memory.refresh_count < refresh_before + 1 &&
               refresh_window_timeout < 2500) begin

            @(negedge clk);
            refresh_window_timeout = refresh_window_timeout + 1;

        end

        if (memory.refresh_count < refresh_before + 1)
            $fatal(1,
                "ERRORE: primo refresh non rilevato");

        // Memorizza il ciclo del primo refresh.
        refresh_window_start_cycle = tb_cycle_count;

        // Attende altri 4095 refresh:
        // totale 4096 comandi AUTO REFRESH.
        refresh_window_timeout = 0;

        while (memory.refresh_count < refresh_before + 4096 &&
               refresh_window_timeout < 5120000) begin

            @(negedge clk);
            refresh_window_timeout = refresh_window_timeout + 1;

        end

        refresh_window_end_cycle = tb_cycle_count;

        if (memory.refresh_count < refresh_before + 4096) begin

            $display("REFRESH OSSERVATI: %0d su 4096",
                     memory.refresh_count - refresh_before);

            $display("INTERVALLO MASSIMO: %0d cicli",
                     max_refresh_gap);

            $display("CICLI TRASCORSI: %0d",
                     refresh_window_end_cycle -
                     refresh_window_start_cycle);

            $fatal(1,
                "ERRORE: 4096 refresh non completati entro 64 ms");

        end

        // Controllo della durata effettiva.
        if ((refresh_window_end_cycle -
             refresh_window_start_cycle) > 5120000)
            $fatal(1,
                "ERRORE: finestra refresh superiore a 64 ms");

        $display("OK: 4096 refresh completati");

        $display("Durata finestra: %0d cicli",
                 refresh_window_end_cycle -
                 refresh_window_start_cycle);

        $display("Intervallo massimo tra refresh: %0d cicli",
                 max_refresh_gap);


        $display("----------------------------------------");
        $display(" RISULTATO: TEST SUPERATO");
        $display("----------------------------------------");

        $finish;
    end

endmodule


// ============================================================
// MODELLO COMPORTAMENTALE SDRAM
// Alliance Memory AS4C4M16SA-7BCN
//
// Clock simulazione: 80 MHz
// Burst length: 1
// CAS latency: 2
// Auto-precharge
//
// Controlli temporali:
// tRCD = 3 cicli
// tRP  = 3 cicli
// tRAS = 5 cicli
// tWR  = 2 cicli
// tRFC = 7 cicli
// tRTP = 2 cicli
// tRRD = 2 cicli
//
// Modello di verifica, non modello elettrico completo.
// ============================================================

module SDRAM_MODEL (
    input clk,
    input cke,
    input cs_n,
    input ras_n,
    input cas_n,
    input we_n,
    input [11:0] addr,
    input [1:0] ba,
    input [1:0] dqm,
    inout [15:0] dq
);

    localparam integer T_RCD = 3;
    localparam integer T_RP  = 3;
    localparam integer T_RAS = 5;
    localparam integer T_WR  = 2;
    localparam integer T_RFC = 7;
    localparam integer T_RTP = 2;
    localparam integer T_RRD = 2;

    reg [15:0] mem [0:4194303];

    reg [11:0] active_row [0:3];
    reg [3:0] bank_active;

    reg [15:0] mode_register;
    reg [15:0] ext_mode_register;

    reg [15:0] dq_out;
    reg dq_oe;

    reg [21:0] read_index;
    integer read_count;

    integer cycle_count;
    integer activate_cycle [0:3];
    integer bank_ready_cycle [0:3];

    integer last_activate_cycle;
    integer refresh_busy_until;

    integer refresh_count;
    integer k;
    integer earliest_precharge;

    wire [15:0] dq_in = dq;

    // uscita valida tAC dopo il fronte, mantenuta tOH dopo il successivo
    // (scritto senza ritardi su valori 'z', che Verilator non accetta)
    reg [15:0] dq_pin;
    reg        pin_oe = 0;

    always @(posedge dq_oe) begin
        dq_pin <= #5.4 dq_out;
        pin_oe <= #5.4 1'b1;
    end
    always @(negedge dq_oe) pin_oe <= #2.7 1'b0;

    assign dq = pin_oe ? dq_pin : 16'hzzzz;

    initial begin
        bank_active = 4'b0000;

        mode_register = 0;
        ext_mode_register = 0;

        dq_out = 0;
        dq_oe = 0;

        read_index = 0;
        read_count = 0;

        cycle_count = 0;
        last_activate_cycle = -100000;
        refresh_busy_until = 0;

        refresh_count = 0;

        for (k = 0; k < 4; k = k + 1) begin
            active_row[k] = 0;
            activate_cycle[k] = -100000;
            bank_ready_cycle[k] = 0;
        end
    end

    // --------------------------------------------------------
    // Modello SDRAM e controlli temporali
    // --------------------------------------------------------

    always @(posedge clk) begin

        cycle_count = cycle_count + 1;

        if (!cke || cs_n) begin
            dq_oe <= 0;
        end
        else begin

            // --------------------------------------------
            // Gestione uscita dati READ, CAS latency 2
            // --------------------------------------------

            if (dq_oe)
                dq_oe <= 0;

            if (read_count > 0) begin

                if (read_count == 1) begin
                    dq_out <= mem[read_index];
                    dq_oe <= 1;
                    read_count <= 0;
                end
                else begin
                    read_count <= read_count - 1;
                end
            end

            // --------------------------------------------
            // Decodifica comando SDRAM
            // --------------------------------------------

            if ({ras_n, cas_n, we_n} != 3'b111) begin

                // Nessun comando durante il recupero refresh
                if (cycle_count < refresh_busy_until)
                    $fatal(1,
                        "VIOLAZIONE tRFC al ciclo %0d",
                        cycle_count);

            end

            if (cke && !cs_n) begin
                case ({ras_n, cas_n, we_n})

                // ========================================
                // ACTIVE
                // ========================================

                3'b011: begin

                    if (bank_active[ba])
                        $fatal(1,
                            "ACTIVE su banco gia' attivo: %0d",
                            ba);

                    if (cycle_count < bank_ready_cycle[ba])
                        $fatal(1,
                            "VIOLAZIONE tRP/tRC banco %0d ciclo %0d",
                            ba, cycle_count);

                    if ((cycle_count - last_activate_cycle) < T_RRD)
                        $fatal(1,
                            "VIOLAZIONE tRRD al ciclo %0d",
                            cycle_count);

                    bank_active[ba] = 1'b1;
                    active_row[ba] = addr;
                    activate_cycle[ba] = cycle_count;

                    last_activate_cycle = cycle_count;

                end

                // ========================================
                // READ
                // ========================================

                3'b101: begin

                    if (!bank_active[ba])
                        $fatal(1,
                            "READ senza ACTIVE, banco %0d",
                            ba);

                    if ((cycle_count - activate_cycle[ba]) < T_RCD)
                        $fatal(1,
                            "VIOLAZIONE tRCD READ banco %0d",
                            ba);

                    if (!addr[10])
                        $fatal(1,
                            "READ senza auto-precharge");

                    if (dqm != 2'b00)
                        $fatal(1,
                            "DQM non valido durante READ");

                    read_index = {
                        ba,
                        active_row[ba],
                        addr[7:0]
                    };

                    read_count <= 1;

                    // Auto-precharge:
                    // attesa del maggiore tra tRAS e tRTP
                    earliest_precharge =
                        activate_cycle[ba] + T_RAS;

                    if ((cycle_count + T_RTP) > earliest_precharge)
                        earliest_precharge = cycle_count + T_RTP;

                    bank_active[ba] = 1'b0;

                    bank_ready_cycle[ba] =
                        earliest_precharge + T_RP;

                end

                // ========================================
                // WRITE
                // ========================================

                3'b100: begin

                    if (!bank_active[ba])
                        $fatal(1,
                            "WRITE senza ACTIVE, banco %0d",
                            ba);

                    if ((cycle_count - activate_cycle[ba]) < T_RCD)
                        $fatal(1,
                            "VIOLAZIONE tRCD WRITE banco %0d",
                            ba);

                    if (!addr[10])
                        $fatal(1,
                            "WRITE senza auto-precharge");

                    if ((^dq_in) === 1'bx)
                        $fatal(1,
                            "BUS DQ non valido durante WRITE");

                    if (dqm[0] === 1'b0)
                        mem[{ba, active_row[ba], addr[7:0]}][7:0]
                            = dq_in[7:0];

                    if (dqm[1] === 1'b0)
                        mem[{ba, active_row[ba], addr[7:0]}][15:8]
                            = dq_in[15:8];

                    // Auto-precharge:
                    // attesa del maggiore tra tRAS e tWR
                    earliest_precharge =
                        activate_cycle[ba] + T_RAS;

                    if ((cycle_count + T_WR) > earliest_precharge)
                        earliest_precharge = cycle_count + T_WR;

                    bank_active[ba] = 1'b0;

                    bank_ready_cycle[ba] =
                        earliest_precharge + T_RP;

                end

                // ========================================
                // PRECHARGE
                // ========================================

                3'b010: begin

                    if (addr[10]) begin

                        // PRECHARGE ALL
                        for (k = 0; k < 4; k = k + 1) begin

                            if (bank_active[k]) begin

                                if ((cycle_count - activate_cycle[k]) < T_RAS)
                                    $fatal(1,
                                        "VIOLAZIONE tRAS PRECHARGE banco %0d",
                                        k);

                                bank_active[k] = 1'b0;

                            end
                            else if (cycle_count < bank_ready_cycle[k]) begin

                                $fatal(1,
                                    "PRECHARGE ALL prematuro banco %0d",
                                    k);

                            end

                            bank_ready_cycle[k] = cycle_count + T_RP;

                        end

                    end
                    else begin

                        // PRECHARGE singolo banco
                        if (bank_active[ba]) begin

                            if ((cycle_count - activate_cycle[ba]) < T_RAS)
                                $fatal(1,
                                    "VIOLAZIONE tRAS banco %0d",
                                    ba);

                            bank_active[ba] = 1'b0;

                        end
                        else if (cycle_count < bank_ready_cycle[ba]) begin

                            $fatal(1,
                                "PRECHARGE prematuro banco %0d",
                                ba);

                        end

                        bank_ready_cycle[ba] = cycle_count + T_RP;

                    end

                end

                // ========================================
                // AUTO REFRESH
                // ========================================

                3'b001: begin

                    for (k = 0; k < 4; k = k + 1) begin

                        if (bank_active[k])
                            $fatal(1,
                                "REFRESH con banco %0d attivo",
                                k);

                        if (cycle_count < bank_ready_cycle[k])
                            $fatal(1,
                                "REFRESH prima del completamento tRP banco %0d",
                                k);

                    end

                    refresh_count = refresh_count + 1;

                    refresh_busy_until = cycle_count + T_RFC;

                end

                // ========================================
                // LOAD MODE REGISTER
                // ========================================

                3'b000: begin

                    for (k = 0; k < 4; k = k + 1) begin

                        if (bank_active[k])
                            $fatal(1,
                                "MODE REGISTER con banco attivo");

                        if (cycle_count < bank_ready_cycle[k])
                            $fatal(1,
                                "MODE REGISTER prima del completamento tRP");

                    end

                    if (ba == 2'b00) begin

                        mode_register = addr;

                        if (addr[2:0] != 3'b000)
                            $fatal(1,
                                "MODE REGISTER: burst length non valido");

                        if (addr[6:4] != 3'b010)
                            $fatal(1,
                                "MODE REGISTER: CAS latency non pari a 2");

                        if (addr[9] != 1'b1)
                            $fatal(1,
                                "MODE REGISTER: write burst non singolo");

                    end
                    else if (ba == 2'b01) begin

                        ext_mode_register = addr;

                    end
                    else begin

                        $fatal(1,
                            "MODE REGISTER: banco BA non valido");

                    end

                end

                // ========================================
                // NOP
                // ========================================

                3'b111: begin
                end

                default: begin
                    $fatal(1,
                        "Comando SDRAM non riconosciuto");
                end

            endcase
            end

        end

    end

    // Un comando vale solo se CKE era gia' alto al fronte precedente
    reg cke_prima = 1'b0;

    always @(posedge clk) begin
        if (cke === 1'b1 && cs_n === 1'b0 &&
            {ras_n, cas_n, we_n} !== 3'b111 && cke_prima !== 1'b1)
            $fatal(1, "ERRORE: comando senza CKE alto al ciclo precedente");
        cke_prima <= cke;
    end

endmodule
