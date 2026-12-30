using System.Globalization;
using Avalonia.Data.Converters;
using Avalonia.Media;

namespace CcRan.Ui.Views;

/// <summary>
/// SVG のパス記法の文字列を <see cref="Geometry"/> にする（<c>Geometry.Parse</c>）。
/// 同じ文字列は一度だけ解析して使い回す。null と空文字は null。
/// AXAML では <c>{x:Static views:IconGeometry.Instance}</c> で使う。UI スレッドだけで使う。
/// </summary>
public sealed class IconGeometry : IValueConverter
{
    public static readonly IconGeometry Instance = new();

    private readonly Dictionary<string, Geometry> _cache = [];

    public object? Convert(object? value, Type targetType, object? parameter, CultureInfo culture)
    {
        if (value is not string { Length: > 0 } path)
        {
            return null;
        }

        if (!_cache.TryGetValue(path, out var geometry))
        {
            geometry = Geometry.Parse(path);
            _cache[path] = geometry;
        }

        return geometry;
    }

    public object? ConvertBack(object? value, Type targetType, object? parameter, CultureInfo culture) =>
        throw new NotSupportedException();
}
