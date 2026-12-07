------------------------------------------------------------------------------
-- Vendor-neutral RAM primitives for the Genesis core.
--
-- The original MiSTer/Pocket RTL used Altera altsyncram/altdpram megafunctions.
-- This file replaces them with inferred RAMs which Vivado maps to Xilinx
-- BRAM/LUTRAM.  Port semantics (including the cs "chip select" returning all
-- ones when inactive) are kept identical to the original file.
------------------------------------------------------------------------------

LIBRARY ieee;
USE ieee.std_logic_1164.all;
USE ieee.numeric_std.all;

ENTITY spram IS
    generic (
        addr_width    : integer := 8;
        data_width    : integer := 8;
        mem_init_file : string := " ";
        mem_name      : string := "MEM"
    );
    PORT (
        clock   : in  STD_LOGIC;
        address : in  STD_LOGIC_VECTOR (addr_width-1 DOWNTO 0);
        data    : in  STD_LOGIC_VECTOR (data_width-1 DOWNTO 0) := (others => '0');
        enable  : in  STD_LOGIC := '1';
        wren    : in  STD_LOGIC := '0';
        byteena : in  STD_LOGIC_VECTOR ((data_width/8)-1 DOWNTO 0) := (others => '1');
        q       : out STD_LOGIC_VECTOR (data_width-1 DOWNTO 0);
        cs      : in  STD_LOGIC := '1'
    );
END ENTITY spram;

ARCHITECTURE SYN OF spram IS
    type mem_t is array (0 to 2**addr_width-1) of std_logic_vector(data_width-1 DOWNTO 0);
    signal mem : mem_t := (others => (others => '0'));
    signal q0  : std_logic_vector(data_width-1 DOWNTO 0);
BEGIN
    q <= q0 when cs = '1' else (others => '1');

    PROCESS(clock)
    BEGIN
        IF rising_edge(clock) THEN
            IF enable = '1' THEN
                IF wren = '1' THEN
                    FOR b IN 0 TO (data_width/8)-1 LOOP
                        IF byteena(b) = '1' THEN
                            mem(to_integer(unsigned(address)))(8*(b+1)-1 DOWNTO 8*b)
                                <= data(8*(b+1)-1 DOWNTO 8*b);
                        END IF;
                    END LOOP;
                END IF;
                q0 <= mem(to_integer(unsigned(address)));
            END IF;
        END IF;
    END PROCESS;
END ARCHITECTURE;


------------------------------------------------------------------------------
-- Single port Block RAM with specific size (kept for source compatibility)
------------------------------------------------------------------------------


LIBRARY ieee;
USE ieee.std_logic_1164.all;
USE ieee.numeric_std.all;

ENTITY spram_sz IS
    generic (
        addr_width    : integer := 8;
        data_width    : integer := 8;
        numwords      : integer := 2**8;
        mem_init_file : string := " ";
        mem_name      : string := "MEM"
    );
    PORT (
        clock   : in  STD_LOGIC;
        address : in  STD_LOGIC_VECTOR (addr_width-1 DOWNTO 0);
        data    : in  STD_LOGIC_VECTOR (data_width-1 DOWNTO 0) := (others => '0');
        enable  : in  STD_LOGIC := '1';
        wren    : in  STD_LOGIC := '0';
        byteena : in  STD_LOGIC_VECTOR ((data_width/8)-1 DOWNTO 0) := (others => '1');
        q       : out STD_LOGIC_VECTOR (data_width-1 DOWNTO 0);
        cs      : in  STD_LOGIC := '1'
    );
END ENTITY spram_sz;

ARCHITECTURE SYN OF spram_sz IS
BEGIN
    i_spram : entity work.spram
        generic map (addr_width, data_width, mem_init_file, mem_name)
        port map (clock, address, data, enable, wren, byteena, q, cs);
END ARCHITECTURE;


------------------------------------------------------------------------------
-- True dual port RAM, same width on both ports
------------------------------------------------------------------------------


LIBRARY ieee;
USE ieee.std_logic_1164.all;
USE ieee.numeric_std.all;

ENTITY dpram_dif IS
    generic (
        addr_width_a  : integer := 8;
        data_width_a  : integer := 8;
        addr_width_b  : integer := 8;
        data_width_b  : integer := 8;
        mem_init_file : string := " "
    );
    PORT (
        clock     : in  STD_LOGIC;
        address_a : in  STD_LOGIC_VECTOR (addr_width_a-1 DOWNTO 0);
        data_a    : in  STD_LOGIC_VECTOR (data_width_a-1 DOWNTO 0) := (others => '0');
        enable_a  : in  STD_LOGIC := '1';
        wren_a    : in  STD_LOGIC := '0';
        q_a       : out STD_LOGIC_VECTOR (data_width_a-1 DOWNTO 0);
        cs_a      : in  STD_LOGIC := '1';
        address_b : in  STD_LOGIC_VECTOR (addr_width_b-1 DOWNTO 0) := (others => '0');
        data_b    : in  STD_LOGIC_VECTOR (data_width_b-1 DOWNTO 0) := (others => '0');
        enable_b  : in  STD_LOGIC := '1';
        wren_b    : in  STD_LOGIC := '0';
        q_b       : out STD_LOGIC_VECTOR (data_width_b-1 DOWNTO 0);
        cs_b      : in  STD_LOGIC := '1'
    );
END ENTITY;

ARCHITECTURE SYN OF dpram_dif IS
    -- Two completely separate templates: Vivado 2025.2 crashes when an
    -- unused high-byte array exists in the RATIO = 1 configuration.
    constant RATIO : integer := data_width_b / data_width_a;
    signal q0_a : std_logic_vector(data_width_a-1 DOWNTO 0);
    signal q0_b : std_logic_vector(data_width_b-1 DOWNTO 0);
BEGIN
    ASSERT (RATIO = 1 OR RATIO = 2)
        REPORT "dpram_dif: unsupported width ratio" SEVERITY FAILURE;

    q_a <= q0_a when cs_a = '1' else (others => '1');
    q_b <= q0_b when cs_b = '1' else (others => '1');

    same_width: IF RATIO = 1 GENERATE
        type mem_t is array (0 to 2**addr_width_a-1)
            of std_logic_vector(data_width_a-1 DOWNTO 0);
        signal mem : mem_t;
    BEGIN
        PROCESS(clock)
        BEGIN
            IF rising_edge(clock) THEN
                IF enable_a = '1' THEN
                    IF wren_a = '1' THEN
                        mem(to_integer(unsigned(address_a))) <= data_a;
                    END IF;
                    q0_a <= mem(to_integer(unsigned(address_a)));
                END IF;
            END IF;
        END PROCESS;

        PROCESS(clock)
        BEGIN
            IF rising_edge(clock) THEN
                IF enable_b = '1' THEN
                    IF wren_b = '1' THEN
                        mem(to_integer(unsigned(address_b))) <= data_b(data_width_a-1 DOWNTO 0);
                    END IF;
                    q0_b <= mem(to_integer(unsigned(address_b)));
                END IF;
            END IF;
        END PROCESS;
    END GENERATE same_width;

    wide_b: IF RATIO = 2 GENERATE
        type mem_t is array (0 to 2**addr_width_a-1)
            of std_logic_vector(data_width_a-1 DOWNTO 0);
        signal mem_lo : mem_t;
        signal mem_hi : mem_t;
    BEGIN
        PROCESS(clock)
        BEGIN
            IF rising_edge(clock) THEN
                IF enable_a = '1' THEN
                    IF wren_a = '1' THEN
                        mem_lo(to_integer(unsigned(address_a))) <= data_a;
                    END IF;
                    q0_a <= mem_lo(to_integer(unsigned(address_a)));
                END IF;
            END IF;
        END PROCESS;

        PROCESS(clock)
            variable base : integer;
        BEGIN
            IF rising_edge(clock) THEN
                IF enable_b = '1' THEN
                    base := to_integer(unsigned(address_b));
                    IF wren_b = '1' THEN
                        mem_lo(base) <= data_b(data_width_a-1 DOWNTO 0);
                        mem_hi(base) <= data_b(data_width_b-1 DOWNTO data_width_a);
                    END IF;
                    q0_b <= mem_hi(base) & mem_lo(base);
                END IF;
            END IF;
        END PROCESS;
    END GENERATE wide_b;
END ARCHITECTURE;


------------------------------------------------------------------------------


LIBRARY ieee;
USE ieee.std_logic_1164.all;
USE ieee.numeric_std.all;

ENTITY DualPortRAM IS
    generic (
        addrbits  : integer := 8;
        databits  : integer := 8
    );
    PORT (
        clock     : in  STD_LOGIC;
        address_a : in  STD_LOGIC_VECTOR (addrbits-1 DOWNTO 0);
        data_a    : in  STD_LOGIC_VECTOR (databits-1 DOWNTO 0) := (others => '0');
        wren_a    : in  STD_LOGIC := '0';
        q_a       : out STD_LOGIC_VECTOR (databits-1 DOWNTO 0);
        address_b : in  STD_LOGIC_VECTOR (addrbits-1 DOWNTO 0) := (others => '0');
        data_b    : in  STD_LOGIC_VECTOR (databits-1 DOWNTO 0) := (others => '0');
        wren_b    : in  STD_LOGIC := '0';
        q_b       : out STD_LOGIC_VECTOR (databits-1 DOWNTO 0)
    );
END ENTITY;

ARCHITECTURE SYN OF DualPortRAM IS
BEGIN
    i_dpram : entity work.dpram_dif
        generic map (addrbits, databits, addrbits, databits)
        port map (
            clock,
            address_a, data_a, '1', wren_a, q_a, '1',
            address_b, data_b, '1', wren_b, q_b, '1'
        );
END ARCHITECTURE;


------------------------------------------------------------------------------
-- Object cache: four byte-wide RAMs with byte enables
------------------------------------------------------------------------------


LIBRARY ieee;
USE ieee.std_logic_1164.all;
USE ieee.numeric_std.all;

ENTITY obj_cache IS
    PORT (
        byteena_a : IN  STD_LOGIC_VECTOR (3 DOWNTO 0) := (OTHERS => '1');
        clock     : IN  STD_LOGIC  := '1';
        data      : IN  STD_LOGIC_VECTOR (31 DOWNTO 0);
        rdaddress : IN  STD_LOGIC_VECTOR (6 DOWNTO 0);
        wraddress : IN  STD_LOGIC_VECTOR (6 DOWNTO 0);
        wren      : IN  STD_LOGIC  := '0';
        q         : OUT STD_LOGIC_VECTOR (31 DOWNTO 0)
    );
END ENTITY;

ARCHITECTURE SYN OF obj_cache IS
BEGIN
    ram0: entity work.dpram_dif generic map(7,8,7,8)
        port map(clock, rdaddress, (others => '0'), '1', '0', q(7 downto 0), '1',
                 wraddress, data(7 downto 0), '1', wren and byteena_a(0));
    ram1: entity work.dpram_dif generic map(7,8,7,8)
        port map(clock, rdaddress, (others => '0'), '1', '0', q(15 downto 8), '1',
                 wraddress, data(15 downto 8), '1', wren and byteena_a(1));
    ram2: entity work.dpram_dif generic map(7,8,7,8)
        port map(clock, rdaddress, (others => '0'), '1', '0', q(23 downto 16), '1',
                 wraddress, data(23 downto 16), '1', wren and byteena_a(2));
    ram3: entity work.dpram_dif generic map(7,8,7,8)
        port map(clock, rdaddress, (others => '0'), '1', '0', q(31 downto 24), '1',
                 wraddress, data(31 downto 24), '1', wren and byteena_a(3));
END ARCHITECTURE;


------------------------------------------------------------------------------
-- True dual port RAM wrapper
------------------------------------------------------------------------------


LIBRARY ieee;
USE ieee.std_logic_1164.all;
USE ieee.numeric_std.all;

ENTITY dpram IS
    generic (
        addr_width    : integer := 8;
        data_width    : integer := 8;
        mem_init_file : string := " "
    );
    PORT (
        clock     : in  STD_LOGIC;
        address_a : in  STD_LOGIC_VECTOR (addr_width-1 DOWNTO 0);
        data_a    : in  STD_LOGIC_VECTOR (data_width-1 DOWNTO 0) := (others => '0');
        enable_a  : in  STD_LOGIC := '1';
        wren_a    : in  STD_LOGIC := '0';
        q_a       : out STD_LOGIC_VECTOR (data_width-1 DOWNTO 0);
        cs_a      : in  STD_LOGIC := '1';
        address_b : in  STD_LOGIC_VECTOR (addr_width-1 DOWNTO 0) := (others => '0');
        data_b    : in  STD_LOGIC_VECTOR (data_width-1 DOWNTO 0) := (others => '0');
        enable_b  : in  STD_LOGIC := '1';
        wren_b    : in  STD_LOGIC := '0';
        q_b       : out STD_LOGIC_VECTOR (data_width-1 DOWNTO 0);
        cs_b      : in  STD_LOGIC := '1'
    );
END ENTITY;

ARCHITECTURE SYN OF dpram IS
BEGIN
    ram : entity work.dpram_dif
        generic map (addr_width, data_width, addr_width, data_width, mem_init_file)
        port map (
            clock, address_a, data_a, enable_a, wren_a, q_a, cs_a,
            address_b, data_b, enable_b, wren_b, q_b, cs_b
        );
END ARCHITECTURE;
