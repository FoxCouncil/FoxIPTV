// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

namespace FoxIPTV.Views
{
    using System.Collections.Generic;
    using Avalonia.Controls;
    using Avalonia.Layout;
    using Avalonia.Media;

    internal static class StatGrid
    {
        private const double HeadingOpacity = 0.6;

        public static void Show(Grid grid, IReadOnlyList<string[]> rows, bool hasHeading = false)
        {
            var columns = grid.ColumnDefinitions.Count;

            if (grid.Children.Count != rows.Count * columns)
            {
                grid.Children.Clear();
                grid.RowDefinitions.Clear();

                for (var row = 0; row < rows.Count; row++)
                {
                    grid.RowDefinitions.Add(new RowDefinition(GridLength.Auto));

                    for (var column = 0; column < columns; column++)
                    {
                        var cell = new TextBlock { TextTrimming = TextTrimming.CharacterEllipsis, HorizontalAlignment = grid.ColumnDefinitions[column].Width.IsAuto ? HorizontalAlignment.Right : HorizontalAlignment.Left, Opacity = hasHeading && row == 0 ? HeadingOpacity : 1 };

                        Grid.SetRow(cell, row);
                        Grid.SetColumn(cell, column);

                        grid.Children.Add(cell);
                    }
                }
            }

            for (var row = 0; row < rows.Count; row++)
            {
                for (var column = 0; column < columns; column++)
                {
                    ((TextBlock)grid.Children[row * columns + column]).Text = column < rows[row].Length ? rows[row][column] : string.Empty;
                }
            }
        }
    }
}
