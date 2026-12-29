using CcRan.Ui.Core.Tests.Contract;
using Microsoft.Data.Sqlite;

namespace CcRan.Ui.Core.Tests;

/// <summary>
/// 一時ディレクトリに、実ファイルの DB（WAL）を作る。<c>001_init.sql</c> の後に
/// <c>contracts/fixtures/db-seeds/&lt;seed&gt;.sql</c> を順に流す。Dispose でディレクトリごと消す。
/// </summary>
internal sealed class TestDb : IDisposable
{
    private readonly string _root;

    private TestDb(string root, string directory)
    {
        _root = root;
        Directory = directory;
        Path = System.IO.Path.Combine(directory, "cc-ran.db");
    }

    /// <summary>DB を置いたディレクトリ（データディレクトリの代わり）。</summary>
    public string Directory { get; }

    /// <summary>DB のファイルのパス。</summary>
    public string Path { get; }

    /// <summary>seed の名前（拡張子なし）を順に流した DB を作る。</summary>
    public static TestDb Create(params string[] seeds) => CreateIn(null, seeds);

    /// <summary>一時ディレクトリの下の subDirectory（null なら一時ディレクトリそのもの）に DB を作る。</summary>
    public static TestDb CreateIn(string? subDirectory, params string[] seeds)
    {
        var root = System.IO.Path.Combine(System.IO.Path.GetTempPath(), "cc-ran-ui-tests", Guid.NewGuid().ToString("N"));
        var directory = subDirectory is null ? root : System.IO.Path.Combine(root, subDirectory);
        System.IO.Directory.CreateDirectory(directory);
        var db = new TestDb(root, directory);
        db.Exec("PRAGMA journal_mode=WAL");
        db.Exec(File.ReadAllText(ContractPaths.InitSql));
        foreach (var seed in seeds)
        {
            db.Exec(File.ReadAllText(SeedPath(seed)));
        }

        return db;
    }

    /// <summary><c>db-seeds/&lt;seed&gt;.sql</c> のパス。</summary>
    public static string SeedPath(string seed) => System.IO.Path.Combine(ContractPaths.DbSeeds, seed + ".sql");

    /// <summary>heartbeat を今にして、<c>daemon_alive = 1</c> にする。</summary>
    public TestDb WithFreshHeartbeat()
    {
        Exec($"UPDATE monitor_state SET daemon_heartbeat_at = {DateTimeOffset.UtcNow.ToUnixTimeMilliseconds()}");
        return this;
    }

    /// <summary>読み書きの接続（プールなし）を開く。呼び出し側が閉じる。</summary>
    public SqliteConnection OpenWriter()
    {
        var connection = new SqliteConnection(new SqliteConnectionStringBuilder { DataSource = Path, Pooling = false }.ToString());
        connection.Open();
        return connection;
    }

    /// <summary>SQL を 1 回流す（複数の文でもよい）。</summary>
    public void Exec(string sql)
    {
        using var connection = OpenWriter();
        using var command = connection.CreateCommand();
        command.CommandText = sql;
        command.ExecuteNonQuery();
    }

    /// <summary>最初の行の最初の列。</summary>
    public object? Scalar(string sql)
    {
        using var connection = OpenWriter();
        using var command = connection.CreateCommand();
        command.CommandText = sql;
        return command.ExecuteScalar();
    }

    /// <summary>最初の列をすべて文字列で。</summary>
    public List<string> Column(string sql)
    {
        using var connection = OpenWriter();
        using var command = connection.CreateCommand();
        command.CommandText = sql;
        using var reader = command.ExecuteReader();
        var values = new List<string>();
        while (reader.Read())
        {
            values.Add(reader.GetString(0));
        }

        return values;
    }

    public void Dispose()
    {
        try
        {
            System.IO.Directory.Delete(_root, recursive: true);
        }
        catch (IOException)
        {
            // 他のテストの接続が残っていても、テストの結果には影響させない。
        }
    }
}
