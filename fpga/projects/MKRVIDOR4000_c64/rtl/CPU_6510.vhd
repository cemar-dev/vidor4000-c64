-- CPU 6510: core T65 (6502) con la porta di I/O a $0000-$0001
library ieee;
use ieee.std_logic_1164.all;

entity CPU_6510 is
  port (
    iCLK    : in  std_logic;
    iENABLE : in  std_logic;                      -- un impulso per ciclo CPU
    iRESET  : in  std_logic;
    iIRQ_n  : in  std_logic;
    iNMI_n  : in  std_logic;
    iDATA   : in  std_logic_vector(7 downto 0);
    oDATA   : out std_logic_vector(7 downto 0);
    oADDR   : out std_logic_vector(15 downto 0);
    oWE     : out std_logic;
    iPORT   : in  std_logic_vector(7 downto 0);   -- pin in ingresso
    oPORT   : out std_logic_vector(7 downto 0)    -- valore sui pin
  );
end CPU_6510;

architecture rtl of CPU_6510 is
  signal wA             : std_logic_vector(23 downto 0);
  signal wDI, wDO       : std_logic_vector(7 downto 0);
  signal wRWn, wRESn    : std_logic;
  signal wPORT_SEL      : std_logic;
  signal wPINS          : std_logic_vector(7 downto 0);
  signal rDDR, rPORT    : std_logic_vector(7 downto 0) := (others => '0');
begin

  wRESn <= not iRESET;

  cpu : entity work.T65
    port map (
      Mode    => "00",
      Res_n   => wRESn,
      Enable  => iENABLE,
      Clk     => iCLK,
      Rdy     => '1',
      Abort_n => '1',
      IRQ_n   => iIRQ_n,
      NMI_n   => iNMI_n,
      SO_n    => '1',
      R_W_n   => wRWn,
      A       => wA,
      DI      => wDI,
      DO      => wDO
    );

  wPORT_SEL <= '1' when wA(15 downto 1) = "000000000000000" else '0';
  wPINS     <= (rPORT and rDDR) or (iPORT and not rDDR);

  wDI <= wDO   when wRWn = '0' else
         iDATA when wPORT_SEL = '0' else
         rDDR  when wA(0) = '0' else
         wPINS;

  process (iCLK)
  begin
    if rising_edge(iCLK) then
      if iRESET = '1' then
        rDDR  <= (others => '0');
        rPORT <= (others => '0');
      elsif iENABLE = '1' and wRWn = '0' and wPORT_SEL = '1' then
        if wA(0) = '0' then
          rDDR <= wDO;
        else
          rPORT <= wDO;
        end if;
      end if;
    end if;
  end process;

  oADDR <= wA(15 downto 0);
  oDATA <= wDO;
  oWE   <= not wRWn;
  oPORT <= wPINS;

end rtl;
