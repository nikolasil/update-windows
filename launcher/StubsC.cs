// Stands in for the command window until that one is here.

using System.Threading.Tasks;

namespace UpdateWindowsApp
{
    public class CommandResult { public bool Well, GoesOn; }
    public static class CommandPage
    {
        public static Task<CommandResult> Show(IHost host, string title, string command, string lead, string done, bool onlyLooks) { throw new System.NotSupportedException("The command window isn't here yet."); }
    }
}
