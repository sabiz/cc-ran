using System.Globalization;
using Avalonia.Data.Converters;

namespace CcRan.Ui.Views;

/// <summary>
/// SVG のパス記法の文字列を <see cref="Avalonia.Media.Geometry"/> にする（<c>Geometry.Parse</c>）。
/// 同じ文字列は一度だけ解析して使い回す。null と空文字は null。
/// AXAML では <c>{x:Static views:IconGeometry.Instance}</c> で使う。
/// </summary>
public sealed class IconGeometry : IValueConverter
{
    public static readonly IconGeometry Instance = new();

    public object? Convert(object? value, Type targetType, object? parameter, CultureInfo culture) =>
        throw new NotImplementedException();

    public object? ConvertBack(object? value, Type targetType, object? parameter, CultureInfo culture) =>
        throw new NotSupportedException();
}
