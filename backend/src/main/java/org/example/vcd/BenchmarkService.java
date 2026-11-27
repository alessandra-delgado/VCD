package org.example.vcd;

import org.springframework.stereotype.Service;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.stream.Stream;

@Service
public class BenchmarkService {

    private static final Path path_res = Paths.get("results");

    public record TestResult(
            String test,
            String metric,
            String category,
            int n,
            double mean,
            double stdev,
            double cvPct,
            double min,
            double max
    ){}

    public record BenchmarkExecution(
            String folderName,
            String label,
            String mode,
            String serverIp,
            String dateUtc,
            String virt,
            String osName,
            String cpuModel,
            String notes,
            List<TestResult> metrics
    ){}

    public List<BenchmarkExecution> loadExecutions(){
        List<BenchmarkExecution> executions = new ArrayList<>();
        try (Stream<Path> dirs = Files.list(path_res)){
            /* We keep sub-folder, sort them by date and read files inside*/
            dirs.filter(Files::isDirectory)
                    .filter(dir -> Files.exists(dir.resolve("summary.csv")))
                    .sorted(Comparator.comparing(Path::getFileName).reversed())
                    .forEach(dir -> executions.add(parseExecutionFile(dir)));
        } catch (IOException e){
            throw new RuntimeException(e);
        }
        return executions;
    }

    /* we read info.txt and summary.txt*/
    private BenchmarkExecution parseExecutionFile(Path directory){
        String folderName = directory.getFileName().toString();
        String label = folderName;
        String serverIp = "none";
        String dateUtc = "";
        String virt = "unknown";
        String osName = "";
        String cpuModel = "";
        String notes = "";

        /* We treat info.txt*/
        try{
            for(String line: Files.readAllLines(directory.resolve("info.txt"))){
                if (line.startsWith("label=")){
                    for(String text: line.split(("\\s+"))){
                        if (text.startsWith("label=")){
                            label = text.substring(6);
                        }
                        else if (text.startsWith("server=")){
                            serverIp = text.substring(7);
                        }
                    }
                }
                else if (line.startsWith("notes=")){
                    notes = line.substring(6).trim();
                }
                else if (line.startsWith("date_utc=")){
                    dateUtc = line.substring(9).trim();
                }
                else if (line.startsWith("virt=")){
                    virt = line.substring(5).trim();
                }
                else if (line.startsWith("os=")){
                    osName = line.substring(3).trim();
                }
                else if (line.startsWith("Model name:")){
                    cpuModel = line.substring(11).trim();
                }
            }
        }catch (IOException e){
            throw new RuntimeException(e);
        }
        /* If it was local or remote */
        String mode = ("none".equalsIgnoreCase(serverIp) || serverIp.isBlank()) ? "Local" : "Remote";




        /*We read and stock summary.csv*/
        Path summaryFile = directory.resolve("summary.csv");
        List<TestResult> results = new ArrayList<>();
        try{
            List<String> lines = Files.readAllLines(summaryFile);
            for (int i = 1; i < lines.size(); i++) {
                String[] parts = lines.get(i).split(",", -1);
                if (parts.length < 8) continue;
                String test_name = parts[0].trim();

                results.add(new TestResult(
                        test_name,
                        parts[1].trim(),
                        classCategory(test_name),
                        Integer.parseInt(parts[2].trim()),
                        Double.parseDouble(parts[3].trim()),
                        Double.parseDouble(parts[4].trim()),
                        Double.parseDouble(parts[5].trim()),
                        Double.parseDouble(parts[6].trim()),
                        Double.parseDouble(parts[7].trim())
                ));
            }
        }catch (IOException e){
            throw new RuntimeException(e);
        }
        return new BenchmarkExecution(folderName, label, mode, serverIp, dateUtc, virt, osName, cpuModel,notes,results);
    }

    private String classCategory(String test){
        if (test.startsWith("cpu") || test.startsWith("unixbench")) return "CPU";
        if (test.startsWith("mem") || test.startsWith("stream")) return "Memory";
        if (test.startsWith("fio") || test.startsWith("iozone")) return "Storage";
        if (test.startsWith("net")) return "Network";
        return "Other";
    }







}