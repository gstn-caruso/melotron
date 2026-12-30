class PerformanceProcessSnapshot
  def self.read
    cpu = Process.times
    values = File.foreach("/proc/self/status").each_with_object({}) do |line, data|
      data[:rss_bytes] = Regexp.last_match(1).to_i * 1024 if line =~ /\AVmRSS:\s+(\d+) kB\s*\z/
      data[:threads] = Regexp.last_match(1).to_i if line =~ /\AThreads:\s+(\d+)\s*\z/
    end
    values.merge(cpu_seconds: cpu.utime + cpu.stime)
  rescue SystemCallError, IOError
    { cpu_seconds: cpu.utime + cpu.stime }
  end
end
