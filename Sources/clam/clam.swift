import Foundation

@main
struct ClamCommand {
    static func main() async {
        do {
            let commands = try Commands()
            exit(try await commands.run(Array(CommandLine.arguments.dropFirst())))
        } catch {
            FileHandle.standardError.write(Data("clam: \(error)\n".utf8))
            exit(1)
        }
    }
}
