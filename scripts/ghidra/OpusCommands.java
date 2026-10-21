// Resolve how Directory Opus binds command names to their argument grammars.
//
// The command grammars ("PATH,BACK/S,FORWARD/S,..." for Go) live as UTF-16
// strings in .rdata, but nothing points at them: no pointer array, no table.
// They are reached only from code. So the question "which command does this
// grammar belong to?" is answered by finding the function that loads the
// grammar string and then listing the *other* strings that same function loads
// -- the command name is one of them.
//
// Run with:
//   analyzeHeadless <proj> <name> -import dopus.exe \
//       -scriptPath scripts/ghidra -postScript OpusCommands.java
//
// Output is tab-separated, written to the file named by the OPUS_REPORT
// environment variable (defaulting to stdout).

import ghidra.app.script.GhidraScript;
import ghidra.program.model.address.Address;
import ghidra.program.model.address.AddressSetView;
import ghidra.program.model.data.DataUtilities;
import ghidra.program.model.listing.Data;
import ghidra.program.model.listing.Function;
import ghidra.program.model.listing.Instruction;
import ghidra.program.model.listing.InstructionIterator;
import ghidra.program.model.listing.Listing;
import ghidra.program.model.mem.Memory;
import ghidra.program.model.symbol.Reference;
import ghidra.program.model.symbol.ReferenceIterator;
import ghidra.program.model.symbol.ReferenceManager;

import java.io.PrintWriter;
import java.io.FileWriter;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;
import java.util.TreeSet;

public class OpusCommands extends GhidraScript {

    /** Reads a NUL-terminated UTF-16LE string at an address, or null. */
    private String utf16At(Address address) {
        Memory memory = currentProgram.getMemory();
        StringBuilder builder = new StringBuilder();
        try {
            for (int i = 0; i < 512; i++) {
                Address current = address.add(i * 2L);
                int low = memory.getByte(current) & 0xFF;
                int high = memory.getByte(current.add(1)) & 0xFF;
                int character = low | (high << 8);
                if (character == 0) {
                    break;
                }
                if (character < 32 || character > 126) {
                    return null;
                }
                builder.append((char) character);
            }
        } catch (Exception e) {
            return null;
        }
        return builder.length() == 0 ? null : builder.toString();
    }

    /** Every .rdata string an instruction references. */
    private List<String> stringsReferencedBy(Instruction instruction) {
        List<String> found = new ArrayList<>();
        for (Reference reference : instruction.getReferencesFrom()) {
            Address target = reference.getToAddress();
            if (target == null || !target.isMemoryAddress()) {
                continue;
            }
            String text = utf16At(target);
            if (text != null) {
                found.add(text);
            }
        }
        return found;
    }

    @Override
    public void run() throws Exception {
        String reportPath = System.getenv("OPUS_REPORT");
        PrintWriter out = reportPath == null
                ? new PrintWriter(System.out, true)
                : new PrintWriter(new FileWriter(reportPath));

        Listing listing = currentProgram.getListing();
        ReferenceManager references = currentProgram.getReferenceManager();

        // The command grammar strings sit in one .rdata block. Find them by
        // scanning for UTF-16 strings that look like Opus argument grammars.
        AddressSetView initialized = currentProgram.getMemory().getAllInitializedAddressSet();
        List<Address> grammars = new ArrayList<>();
        for (Address address : initialized.getAddresses(true)) {
            String text = utf16At(address);
            if (text == null || text.length() < 8) {
                continue;
            }
            if ((text.contains("/S") || text.contains("/O[") || text.contains("/K")) && text.contains(",")) {
                grammars.add(address);
            }
        }
        out.println("# grammar strings found\t" + grammars.size());

        Set<String> functionsSeen = new TreeSet<>();
        for (Address grammar : grammars) {
            String grammarText = utf16At(grammar);
            out.println();
            out.println("GRAMMAR\t" + grammar + "\t" + grammarText);

            ReferenceIterator iterator = references.getReferencesTo(grammar);
            boolean anyReference = false;
            while (iterator.hasNext()) {
                Reference reference = iterator.next();
                Address from = reference.getFromAddress();
                Function function = listing.getFunctionContaining(from);
                anyReference = true;
                out.println("  REF\t" + from + "\t"
                        + (function == null ? "<no function>" : function.getName() + " @ " + function.getEntryPoint()));

                if (function == null) {
                    continue;
                }
                String key = function.getEntryPoint().toString();
                if (!functionsSeen.add(key)) {
                    continue;
                }

                // Every string this function loads. The command name, and the
                // names of the arguments, will be among them.
                Set<String> strings = new LinkedHashSet<>();
                InstructionIterator instructions = listing.getInstructions(function.getBody(), true);
                while (instructions.hasNext()) {
                    strings.addAll(stringsReferencedBy(instructions.next()));
                }
                out.println("  FUNCTION\t" + function.getName() + "\t" + function.getEntryPoint());
                for (String text : strings) {
                    out.println("    STR\t" + text);
                }
            }
            if (!anyReference) {
                out.println("  REF\tnone");
            }
        }

        out.flush();
        if (reportPath != null) {
            out.close();
            println("wrote " + reportPath);
        }
    }
}
